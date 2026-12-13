/* ------------------------------------------------------------------
 * scene-bg.js — 场景壁纸（Wallpaper Engine 的 scene 类型）实时渲染桥
 *
 * 为什么需要它：
 *   管理器原来只原生播 Video / Picture / GIF，scene 类壁纸拿不到画面，
 *   只能退而求其次显示 preview 图。工坊里大量场景的 preview 只有
 *   160×160 甚至更小，铺到 2K/4K 屏幕上必然是「糊」的，重启后还会因为
 *   wpType 没持久化被 object-fit:cover 放大得更糊。
 *   真正的画面在 scene.pkg 里，要用 WebGL 引擎解包重建。
 *
 * 做法：
 *   - 渲染核用 webwallgl 3.2.0（MIT，github.com/oneincase/webwallgl，
 *     已随管理器放在 webui/engine/ 下），首次用到场景壁纸时才加载它；
 *   - 包字节：先试 fetch(file://)，被 WebView2 拦下就退回 PowerShell 桥的
 *     分块读取（scenePkg 命令，4MB 一块，拼回 Uint8Array）；
 *   - project.json：同样 fetch 优先、桥兜底（sceneProject 命令）；
 *   - 画布挂进 #bg 的第一个子节点：绝对定位铺满、不吃鼠标事件；
 *   - 壁纸脚本（SceneScript）默认不执行 —— 场景与页面同源，脚本能摸到
 *     chrome.webview 桥（等于本机命令面），只有用户在面板里显式打开才放行。
 *
 * 对外接口（window.SceneBG）：
 *   mount({ id, dir, pkgPath, pkgSize, projectPath, props, fit, fps, quality,
 *           allowScripts, look, force })
 *   unmount() / pause() / resume()
 *   setLook(look) / setFit(fit) / setFps(n) / setQuality(q)
 *   state() / available()
 *   audioScene({ dir, name, enabled, volume }) / audioFile({ path, enabled, volume })
 *   audioStop() / audioSetEnabled(on) / audioSetVolume(0..1) / audioPause(bool) / audioState()
 *   状态变化会派发 window 上的 'scenebg' 事件（detail = state()）
 * ------------------------------------------------------------------ */
(function () {
  'use strict';

  var ENGINE_SRC = 'engine/webwallgl.global.min.js';
  var HOST_ID = 'scenebg';
  var CHUNK = 4 * 1024 * 1024;                 // 桥分块：4MB（后端上限 8MB）
  var MAX_AUTO_BYTES = 128 * 1024 * 1024;      // 超过这个体积不自动加载，免得 4K 显存+内存双爆
  var DEFAULT_FPS = 30;
  var FETCH_TIMEOUT_MS = 15000;

  var engineP = null;      // Promise<WebWallGL>
  var inst = null;         // SceneInstance
  var hostEl = null;       // 承载画布的 div
  var token = 0;           // 换壁纸竞态令牌
  var ctl = null;          // 当前 AbortController
  var failed = Object.create(null);   // 失败过的 id → 原因（不自动重试）
  var lastLook = null;

  var st = { status: 'idle', id: '', error: '', progress: 0, fit: 'cover', fps: DEFAULT_FPS, quality: '', mounted: false };

  function nowMs() { return (window.performance && window.performance.now) ? window.performance.now() : Date.now(); }

  function log() {
    try { console.log.apply(console, ['[SceneBG]'].concat([].slice.call(arguments))); } catch (e) { /* 忽略 */ }
  }

  function emit() {
    try {
      window.dispatchEvent(new CustomEvent('scenebg', { detail: state() }));
    } catch (e) { /* 老内核不支持 CustomEvent 就算了 */ }
  }

  function state() {
    return {
      status: st.status, id: st.id, error: st.error, progress: st.progress,
      fit: st.fit, fps: st.fps, quality: st.quality, mounted: !!inst, paused: !!st.paused
    };
  }

  function setStatus(status, error) {
    st.status = status;
    st.error = error || '';
    if (status !== 'loading') st.progress = status === 'ready' ? 1 : st.progress;
    emit();
  }

  function fmtMB(n) {
    n = Number(n) || 0;
    if (n >= 1048576) return (n / 1048576).toFixed(1) + ' MB';
    return Math.max(1, Math.round(n / 1024)) + ' KB';
  }

  /* 与页面里的 fileUrl 保持一致：盘符段不编码，其余逐段 encodeURIComponent */
  function fileUrlOf(p) {
    if (!p) return '';
    if (/^https?:\/\//i.test(p)) return p;
    if (typeof window.fileUrl === 'function') {
      try { return window.fileUrl(p); } catch (e) { /* 落到下面的本地实现 */ }
    }
    var s = String(p).replace(/\\/g, '/');
    return 'file:///' + s.split('/').map(function (seg, i) { return i === 0 ? seg : encodeURIComponent(seg); }).join('/');
  }

  function baseName(p) {
    var s = String(p || '').replace(/\\/g, '/');
    return s.slice(s.lastIndexOf('/') + 1);
  }

  /* ---------------- 引擎加载 ---------------- */

  function loadEngine(timeoutMs) {
    if (window.WebWallGL && typeof window.WebWallGL.mount === 'function') return Promise.resolve(window.WebWallGL);
    if (engineP) return engineP;
    var limit = timeoutMs || 30000;
    engineP = new Promise(function (resolve, reject) {
      var done = false;
      var timer = setTimeout(function () {
        if (done) return;
        done = true;
        engineP = null;
        reject(new Error('渲染引擎加载超时（' + Math.round(limit / 1000) + 's）'));
      }, limit);
      function settleOk() {
        if (done) return false;
        if (window.WebWallGL && typeof window.WebWallGL.mount === 'function') {
          done = true; clearTimeout(timer); resolve(window.WebWallGL); return true;
        }
        return false;
      }
      function settleBad(msg) {
        if (done) return;
        done = true; clearTimeout(timer); engineP = null;
        reject(new Error(msg));
      }
      if (settleOk()) return;
      var s = document.createElement('script');
      s.src = ENGINE_SRC;
      s.async = true;
      s.onload = function () {
        if (!settleOk()) settleBad('渲染引擎已加载但没挂上 window.WebWallGL');
      };
      s.onerror = function () { settleBad('渲染引擎脚本加载失败：' + ENGINE_SRC); };
      document.head.appendChild(s);
    });
    return engineP;
  }

  /* ---------------- 取字节：fetch 优先，桥兜底 ---------------- */

  async function fetchWhole(url, signal) {
    var local = new AbortController();
    var onAbort = function () { try { local.abort(); } catch (e) { /* 忽略 */ } };
    if (signal) {
      if (signal.aborted) throw new Error('已取消');
      signal.addEventListener('abort', onAbort);
    }
    var timer = setTimeout(function () { try { local.abort(); } catch (e) { /* 忽略 */ } }, FETCH_TIMEOUT_MS);
    try {
      var r = await fetch(url, { signal: local.signal, cache: 'no-store' });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      var buf = await r.arrayBuffer();
      if (!buf || !buf.byteLength) throw new Error('读到 0 字节');
      return new Uint8Array(buf);
    } finally {
      clearTimeout(timer);
      if (signal) signal.removeEventListener('abort', onAbort);
    }
  }

  function decodeB64(b64) {
    var raw = atob(b64);
    var n = raw.length;
    var out = new Uint8Array(n);
    for (var i = 0; i < n; i++) out[i] = raw.charCodeAt(i);
    return out;
  }

  async function bridgeWhole(dir, name, size, signal, onProgress) {
    var apiFn = window.api;
    if (typeof apiFn !== 'function') throw new Error('PowerShell 桥不可用');
    var total = Number(size) || 0;
    var off = 0;
    var parts = [];
    var guard = 0;
    while (!total || off < total) {
      if (signal && signal.aborted) throw new Error('已取消');
      if (++guard > 4096) throw new Error('分块读取次数异常');
      var d = await apiFn('scenePkg', { dir: dir, name: name, off: off, len: CHUNK });
      if (!d || typeof d.b64 !== 'string') throw new Error('分块读取返回异常');
      if (!total && d.size) total = Number(d.size);
      if (!d.b64.length) break;                       // 到文件尾
      var u8 = decodeB64(d.b64);
      parts.push(u8);
      off += u8.length;
      if (onProgress && total) onProgress(Math.min(0.99, off / total));
      if (u8.length <= 0) break;
    }
    var out = new Uint8Array(off);
    var p = 0;
    for (var k = 0; k < parts.length; k++) { out.set(parts[k], p); p += parts[k].length; }
    return out;
  }

  async function projectJson(dir, projectPath, signal) {
    if (projectPath) {
      try {
        var bytes = await fetchWhole(fileUrlOf(projectPath), signal);
        return JSON.parse(new TextDecoder('utf-8').decode(bytes));
      } catch (e) {
        if (signal && signal.aborted) throw e;
        log('project.json fetch 失败，改走桥：', e && e.message);
      }
    }
    if (typeof window.api !== 'function') return null;
    try {
      var d = await window.api('sceneProject', { dir: dir });
      if (!d || typeof d.text !== 'string' || !d.text) return null;
      return JSON.parse(d.text);
    } catch (e) {
      if (signal && signal.aborted) throw e;
      log('project.json 桥读取失败：', e && e.message);
      return null;
    }
  }

  /* ---------------- 壁纸声音（宿主播放器） ----------------
   * 引擎（webwallgl）自己的场景音频有三个硬伤：
   *   1. sound 列表只取第一条就 break —— 其余几首永远轮不到；
   *   2. 播完即止，没有 random 轮播（loop 只认 playbackmode==='loop'）；
   *   3. 我们挂载时传的是 volume:0，等于整条音频链静音。
   * 工坊里这类 LoFi 场景恰恰是 playbackmode:"random" + 十来首 + mintime/maxtime，
   * 所以声音改由宿主自己做：按 scene.json 里 objects[].sound 建播放列表，
   * mp3 字节经 PowerShell 桥按需从 scene.pkg 里取（不整包读进内存）。
   * 另外给「图片 / GIF / 网页」壁纸留了一条「背景音乐」通道（audioFile）。
   */
  var USE_ENGINE_AUDIO = false;        // true = 退回引擎原生出声（只响第一首，应急开关）
  var AUDIO_CHUNK = 4 * 1024 * 1024;   // 桥单次上限 8MB，留一半余量

  var audioSt = { mode: '', key: '', hasAudio: false, enabled: false, playing: false,
                  loading: false, track: '', index: 0, total: 0, layers: 0, volume: 1, error: '' };
  var audioLayers = [];     // 场景音乐：每层一个 <audio>（WE 的 sound 图层可能不止一层）
  var audioPkg = null;      // 解析好的场景音频信息
  var audioSeq = 0;         // 换代令牌：换壁纸时让还在路上的异步读取自己放弃
  var fileEl = null;        // 背景音乐（图片 / GIF / 网页壁纸）
  var fileUrlCur = '';

  function clamp01(n) { n = Number(n); if (!isFinite(n)) return 0; return n < 0 ? 0 : n > 1 ? 1 : n; }
  function revokeUrl(u) { if (!u) return; try { URL.revokeObjectURL(u); } catch (e) { /* 忽略 */ } }

  function anyLayerPlaying() {
    for (var i = 0; i < audioLayers.length; i++) {
      if (audioLayers[i] && audioLayers[i].el && !audioLayers[i].el.paused) return true;
    }
    return false;
  }

  function audioState() {
    var el = fileEl || (audioLayers[0] && audioLayers[0].el) || null;
    var dur = 0, cur = 0;
    if (el) { try { dur = Number(el.duration) || 0; cur = Number(el.currentTime) || 0; } catch (e) { /* 忽略 */ } }
    audioSt.playing = fileEl ? !fileEl.paused : anyLayerPlaying();
    return { mode: audioSt.mode, hasAudio: audioSt.hasAudio, enabled: audioSt.enabled,
             playing: audioSt.playing, loading: audioSt.loading, track: audioSt.track,
             index: audioSt.index, total: audioSt.total, layers: audioSt.layers,
             volume: audioSt.volume, currentTime: cur, duration: dur, error: audioSt.error };
  }

  function stopLayers() {
    for (var i = 0; i < audioLayers.length; i++) {
      var s = audioLayers[i];
      if (!s) continue;
      if (s.timer) { clearTimeout(s.timer); s.timer = 0; }
      if (s.el) {
        try { s.el.pause(); s.el.onended = null; s.el.onerror = null; s.el.removeAttribute('src'); s.el.load(); }
        catch (e) { /* 忽略 */ }
        s.el = null;
      }
      revokeUrl(s.url); s.url = '';
    }
    audioLayers = [];
  }

  function stopFile() {
    if (!fileEl) { fileUrlCur = ''; return; }
    try { fileEl.pause(); fileEl.onerror = null; fileEl.removeAttribute('src'); fileEl.load(); }
    catch (e) { /* 忽略 */ }
    revokeUrl(fileUrlCur);
    fileUrlCur = '';
  }

  function stopAllAudio() {
    audioSeq++;
    stopLayers();
    stopFile();
    audioPkg = null;
    audioSt.track = ''; audioSt.index = 0; audioSt.total = 0; audioSt.layers = 0;
    audioSt.playing = false; audioSt.error = ''; audioSt.loading = false;
    audioSt.hasAudio = false;
  }

  /* --- scene.pkg 条目表：uint32 magicLen | magic | uint32 count | (uint32 nameLen | name | uint32 off | uint32 size)* --- */
  function readU32(u8, o) { return (u8[o] | (u8[o + 1] << 8) | (u8[o + 2] << 16) | (u8[o + 3] << 24)) >>> 0; }

  async function bridgeRange(dir, name, off, len) {
    if (typeof window.api !== 'function') throw new Error('PowerShell 桥不可用');
    var d = await window.api('scenePkg', { dir: dir, name: name, off: Math.floor(off), len: Math.floor(len) });
    if (!d || typeof d.b64 !== 'string') throw new Error('读取场景包失败');
    return decodeB64(d.b64);
  }

  function parsePkgEntries(head) {
    var ml = readU32(head, 0);
    if (ml < 4 || ml > 16) throw new Error('不是 Wallpaper Engine 场景包（magic 长度异常）');
    var i, magic = '';
    for (i = 0; i < ml; i++) magic += String.fromCharCode(head[4 + i]);
    var p = 4 + ml;
    var count = readU32(head, p); p += 4;
    if (!count || count > 20000) throw new Error('场景包条目数异常：' + count);
    var dec = new TextDecoder('utf-8');
    var entries = Object.create(null);
    for (i = 0; i < count; i++) {
      if (p + 4 > head.length) throw new Error('场景包条目表超出读取范围');
      var nl = readU32(head, p); p += 4;
      if (!nl || nl > 1024 || p + nl + 8 > head.length) throw new Error('场景包条目表损坏');
      var nm = dec.decode(head.subarray(p, p + nl)); p += nl;
      var off = readU32(head, p); p += 4;
      var size = readU32(head, p); p += 4;
      entries[nm] = { name: nm, off: off, size: size };
    }
    return { magic: magic, entries: entries, dataStart: p, count: count };
  }

  async function readEntries(dir, name) {
    var tries = [64 * 1024, 1024 * 1024];
    var last = null;
    for (var i = 0; i < tries.length; i++) {
      var head = await bridgeRange(dir, name, 0, tries[i]);
      try { return { meta: parsePkgEntries(head), headSize: head.length }; }
      catch (e) {
        last = e;
        if (!/超出读取范围|条目表损坏/.test(String(e && e.message))) throw e;
      }
    }
    throw last || new Error('场景包条目表读取失败');
  }

  /* WE 的 scene.json：objects[] 里带 sound 数组的就是一条音频层 */
  function soundLayersOf(json) {
    var objs = (json && json.objects) || [];
    var out = [];
    for (var i = 0; i < objs.length; i++) {
      var o = objs[i];
      if (!o || !o.sound || !o.sound.length) continue;
      var list = [], j;
      for (j = 0; j < o.sound.length; j++) {
        var nm = String(o.sound[j] || '').replace(/\\/g, '/');
        if (nm) list.push(nm);
      }
      if (!list.length) continue;
      out.push({
        name: String(o.name || ('声音 ' + (out.length + 1))),
        tracks: list,
        mode: String(o.playbackmode || 'single').toLowerCase(),
        startsilent: !!o.startsilent,
        volume: typeof o.volume === 'number' ? clamp01(o.volume) : 1,
        minTime: Number(o.mintime) || 0,
        maxTime: Number(o.maxtime) || 0
      });
    }
    return out;
  }

  async function loadSceneAudio(dir, name) {
    var got = await readEntries(dir, name);
    var meta = got.meta;
    var json = null;
    var e = meta.entries['scene.json'];
    if (e && e.size > 0 && e.size <= 4 * 1024 * 1024) {
      var raw = await bridgeRange(dir, name, meta.dataStart + e.off, e.size);
      try { json = JSON.parse(new TextDecoder('utf-8').decode(raw)); }
      catch (err) { log('scene.json 解析失败：' + (err && err.message)); }
    }
    var defs = soundLayersOf(json), layers = [];
    for (var i = 0; i < defs.length; i++) {
      var L = defs[i], ok = [];
      for (var j = 0; j < L.tracks.length; j++) {
        var t = meta.entries[L.tracks[j]];
        if (t && t.size > 0) ok.push(t);
      }
      if (!ok.length) continue;
      L.entries = ok;
      layers.push(L);
    }
    return { dir: dir, name: name, dataStart: meta.dataStart, layers: layers };
  }

  async function trackUrl(pkg, entry) {
    var parts = [], got = 0, guard = 0;
    while (got < entry.size) {
      if (++guard > 128) throw new Error('音频分块次数异常');
      var len = Math.min(AUDIO_CHUNK, entry.size - got);
      var chunk = await bridgeRange(pkg.dir, pkg.name, pkg.dataStart + entry.off + got, len);
      if (!chunk.length) throw new Error('音频数据读到 0 字节');
      parts.push(chunk); got += chunk.length;
    }
    var all = new Uint8Array(got), at = 0;
    for (var i = 0; i < parts.length; i++) { all.set(parts[i], at); at += parts[i].length; }
    var ext = (String(entry.name).split('.').pop() || '').toLowerCase();
    var mime = ext === 'mp3' ? 'audio/mpeg'
      : (ext === 'ogg' || ext === 'opus') ? 'audio/ogg'
      : ext === 'flac' ? 'audio/flac'
      : (ext === 'm4a' || ext === 'aac') ? 'audio/mp4' : 'audio/wav';
    return URL.createObjectURL(new Blob([all], { type: mime }));
  }

  function pickIndex(def, prev) {
    var n = def.entries.length;
    if (!n) return -1;
    if (def.mode === 'loop' || n === 1) return 0;
    if (prev < 0) return Math.floor(Math.random() * n);
    var idx = prev;
    for (var g = 0; g < 8 && idx === prev; g++) idx = Math.floor(Math.random() * n);
    return idx === prev ? (prev + 1) % n : idx;
  }

  async function startLayer(pkg, i, my) {
    var def = pkg.layers[i];
    if (!def || !def.entries.length) return;
    var slot = audioLayers[i];
    if (!slot) { slot = { def: def, index: -1, el: null, timer: 0, url: '' }; audioLayers[i] = slot; }
    slot.def = def;
    if (slot.timer) { clearTimeout(slot.timer); slot.timer = 0; }
    var idx = pickIndex(def, slot.index);
    if (idx < 0) idx = 0;
    slot.index = idx;
    var entry = def.entries[idx];
    var url;
    try { url = await trackUrl(pkg, entry); }
    catch (e) {
      if (my !== audioSeq) return;
      audioSt.error = '音频读取失败：' + ((e && e.message) ? e.message : e);
      log(audioSt.error);
      return;
    }
    if (my !== audioSeq) { revokeUrl(url); return; }
    var el = slot.el || document.createElement('audio');
    slot.el = el;
    el.style.display = 'none';
    el.loop = (def.mode === 'loop');
    el.preload = 'auto';
    el.volume = clamp01(audioSt.volume * def.volume);
    el.muted = !audioSt.enabled || audioSt.volume <= 0;
    el.onended = null;
    el.src = url;
    revokeUrl(slot.url);
    slot.url = url;
    if (!el.parentNode) { try { document.body.appendChild(el); } catch (e3) { /* 忽略 */ } }
    audioSt.track = baseName(entry.name);
    audioSt.index = idx + 1;
    audioSt.total = def.entries.length;
    audioSt.layers = pkg.layers.length;
    audioSt.error = '';
    var p = el.play();
    if (p && p.catch) p.catch(function (err) {
      if (my !== audioSeq) return;
      audioSt.error = 'autoplay-blocked';
      log('场景音乐播放被拦：' + (err && err.message));
    });

    var advance = function () {
      if (my !== audioSeq) return;
      if (def.mode === 'single') { audioSt.playing = false; return; }
      startLayer(pkg, i, my);
    };
    el.onended = advance;
    if (def.mode !== 'loop' && def.mode !== 'single' && def.maxTime > 0) {
      var hi = def.maxTime;
      var lo = def.minTime > 0 ? Math.min(def.minTime, hi) : hi;
      var waitMs = (lo + Math.random() * Math.max(0, hi - lo)) * 60000;
      slot.timer = setTimeout(advance, Math.max(8000, waitMs));
    }
  }

  async function startAllLayers() {
    if (!audioPkg) return;
    var my = audioSeq;
    for (var i = 0; i < audioPkg.layers.length; i++) {
      if (my !== audioSeq) return;
      await startLayer(audioPkg, i, my);
    }
  }

  function applyLayersVolume() {
    for (var i = 0; i < audioLayers.length; i++) {
      var s = audioLayers[i];
      if (!s || !s.el) continue;
      var v = clamp01(audioSt.volume * ((s.def && s.def.volume) || 1));
      try { s.el.volume = v; } catch (e) { /* 忽略 */ }
      var want = audioSt.enabled && v > 0;
      s.el.muted = !want;
      if (want && s.el.paused) {
        var p = s.el.play();
        if (p && p.catch) p.catch(function () { /* 忽略 */ });
      }
      if (!want && !s.el.paused) { try { s.el.pause(); } catch (e2) { /* 忽略 */ } }
    }
    audioSt.playing = anyLayerPlaying();
  }

  function applyFileVolume() {
    if (!fileEl) return;
    var v = clamp01(audioSt.volume);
    try { fileEl.volume = v; } catch (e) { /* 忽略 */ }
    var want = audioSt.enabled && v > 0;
    fileEl.muted = !want;
    if (want && fileEl.paused) {
      var p = fileEl.play();
      if (p && p.catch) p.catch(function (err) { audioSt.error = 'autoplay-blocked'; log('背景音乐播放被拦：' + (err && err.message)); });
    }
    if (!want && !fileEl.paused) { try { fileEl.pause(); } catch (e2) { /* 忽略 */ } }
    audioSt.playing = !fileEl.paused;
  }

  async function audioScene(opts) {
    opts = opts || {};
    var dir = String(opts.dir || '');
    var name = String(opts.name || 'scene.pkg');
    audioSt.volume = clamp01(opts.volume == null ? audioSt.volume : opts.volume);
    audioSt.enabled = opts.enabled !== false;
    if (!dir) { return audioStop(); }
    var key = 'scene:' + dir + '|' + name;
    if (key === audioSt.key && audioPkg) {
      audioSt.mode = 'scene';
      if (audioSt.enabled && audioPkg.layers.length && !audioLayers.length) await startAllLayers();
      else applyLayersVolume();
      return audioState();
    }
    stopAllAudio();
    audioSt.key = key; audioSt.mode = 'scene'; audioSt.loading = true;
    var my = audioSeq;
    try {
      var pkg = await loadSceneAudio(dir, name);
      if (my !== audioSeq) return audioState();
      audioPkg = pkg;
      audioSt.loading = false;
      audioSt.layers = pkg.layers.length;
      audioSt.hasAudio = pkg.layers.length > 0;
      var cnt = 0;
      for (var i = 0; i < pkg.layers.length; i++) cnt = Math.max(cnt, pkg.layers[i].entries.length);
      audioSt.total = cnt;
      if (!audioSt.hasAudio) { log('这张场景没有音轨'); return audioState(); }
      if (audioSt.enabled) await startAllLayers();
    } catch (e) {
      if (my !== audioSeq) return audioState();
      audioSt.loading = false;
      audioSt.hasAudio = false;
      audioSt.error = '场景音乐读取失败：' + ((e && e.message) ? e.message : e);
      log(audioSt.error);
    }
    return audioState();
  }

  async function audioFile(opts) {
    opts = opts || {};
    var src = String(opts.path || '');
    audioSt.volume = clamp01(opts.volume == null ? audioSt.volume : opts.volume);
    audioSt.enabled = opts.enabled !== false;
    if (!src) { return audioStop(); }
    var key = 'file:' + src;
    if (key === audioSt.key && fileEl) {
      audioSt.mode = 'file';
      applyFileVolume();
      return audioState();
    }
    stopAllAudio();
    audioSt.key = key; audioSt.mode = 'file'; audioSt.hasAudio = true;
    var url = fileUrlOf(src);
    if (!fileEl) {
      fileEl = document.createElement('audio');
      fileEl.id = 'sndfile';
      fileEl.loop = true;
      fileEl.preload = 'auto';
      fileEl.style.display = 'none';
      try { document.body.appendChild(fileEl); } catch (e) { /* 忽略 */ }
    }
    fileEl.onerror = function () {
      audioSt.error = '背景音乐读取失败（格式可能不被支持）';
      audioSt.playing = false;
    };
    fileEl.src = url;
    fileUrlCur = url;
    audioSt.track = baseName(src);
    audioSt.index = 1; audioSt.total = 1; audioSt.layers = 1;
    audioSt.error = '';
    applyFileVolume();
    return audioState();
  }

  function audioStop() {
    stopAllAudio();
    audioSt.key = ''; audioSt.mode = ''; audioSt.hasAudio = false;
    return audioState();
  }

  function audioSetEnabled(on) {
    audioSt.enabled = !!on;
    if (audioSt.mode === 'file') { applyFileVolume(); return audioState(); }
    if (audioSt.mode === 'scene') {
      if (audioSt.enabled && audioPkg && audioPkg.layers.length && !audioLayers.length) startAllLayers();
      else applyLayersVolume();
    }
    return audioState();
  }

  function audioSetVolume(v) {
    audioSt.volume = clamp01(v);
    if (audioSt.mode === 'file') applyFileVolume();
    else if (audioSt.mode === 'scene') applyLayersVolume();
    return audioState();
  }

  function audioPauseAll(paused) {
    var list = [fileEl], i;
    for (i = 0; i < audioLayers.length; i++) if (audioLayers[i]) list.push(audioLayers[i].el);
    for (i = 0; i < list.length; i++) {
      var el = list[i];
      if (!el) continue;
      try {
        if (paused) el.pause();
        else if (audioSt.enabled) {
          var p = el.play();
          if (p && p.catch) p.catch(function () { /* 忽略 */ });
        }
      } catch (e) { /* 忽略 */ }
    }
    audioSt.playing = fileEl ? !fileEl.paused : anyLayerPlaying();
  }

  /* ---------------- 画布宿主 ---------------- */

  function ensureHost() {
    var bg = document.getElementById('bg');
    if (!bg) return null;
    if (!hostEl) {
      var old = document.getElementById(HOST_ID);
      if (old) old.parentNode.removeChild(old);
      hostEl = document.createElement('div');
      hostEl.id = HOST_ID;
      hostEl.setAttribute('aria-hidden', 'true');
    }
    hostEl.style.cssText = 'position:absolute;left:0;top:0;width:100%;height:100%;' +
      'overflow:hidden;pointer-events:none;background:#000;z-index:0;opacity:0;' +
      'transition:opacity .6s ease;transform-origin:50% 50%;will-change:opacity,transform;';
    if (hostEl.parentNode !== bg) bg.appendChild(hostEl);
    return hostEl;
  }

  function clearHost() {
    if (!hostEl) return;
    while (hostEl.firstChild) hostEl.removeChild(hostEl.firstChild);
    if (hostEl.parentNode) hostEl.parentNode.removeChild(hostEl);
    hostEl = null;
  }

  function applyLookTo(el, look) {
    if (!el) return;
    var l = Object.assign({ blur: 0, brightness: 100, contrast: 100, saturation: 100, flip: false, posX: 0, posY: 0, zoom: 100, opacity: 100 }, look || {});
    lastLook = l;
    el.style.filter = 'blur(' + (Number(l.blur) || 0) + 'px) brightness(' + (l.brightness == null ? 100 : l.brightness) + '%) ' +
      'contrast(' + (l.contrast == null ? 100 : l.contrast) + '%) saturate(' + (l.saturation == null ? 100 : l.saturation) + '%)';
    el.style.opacity = String((l.opacity == null ? 100 : l.opacity) / 100);
    el.style.transform = 'translate(' + (Number(l.posX) || 0) + '%, ' + (Number(l.posY) || 0) + '%) ' +
      'scale(' + ((l.zoom == null ? 100 : Number(l.zoom)) / 100) + ') scaleX(' + (l.flip ? -1 : 1) + ')';
  }

  /* ---------------- 生命周期 ---------------- */

  function destroyInstance() {
    if (ctl) { try { ctl.abort(); } catch (e) { /* 忽略 */ } ctl = null; }
    if (inst) {
      try { inst.destroy(); } catch (e) { log('destroy 失败：', e && e.message); }
      inst = null;
    }
    st.mounted = false;
    st.paused = false;
  }

  function unmount() {
    token++;
    destroyInstance();
    clearHost();
    st.requested = false;
    lastLook = null;
    setStatus('idle');
  }

  function pause() {
    if (!inst) return false;
    try { inst.pause(); st.paused = true; emit(); return true; } catch (e) { return false; }
  }

  function resume() {
    if (!inst) return false;
    try { inst.resume(); st.paused = false; emit(); return true; } catch (e) { return false; }
  }

  function setLook(look) {
    applyLookTo(hostEl, look);
  }

  /* 页面里的「填充」是 object-fit:fill；引擎认 'stretch'，这里归一一下 */
  function normalizeFit(fit) {
    if (fit === 'fill') return 'stretch';
    if (fit === 'cover' || fit === 'contain' || fit === 'stretch') return fit;
    return 'cover';
  }

  function setFit(fit) {
    st.fit = normalizeFit(fit || 'cover');
    if (!inst) return;
    try { inst.setFit(st.fit); } catch (e) { log('setFit 失败：', e && e.message); }
  }

  function setFps(n) {
    st.fps = Math.max(12, Math.min(60, Number(n) || DEFAULT_FPS));
    if (!inst) return;
    try { inst.setFps(st.fps); } catch (e) { log('setFps 失败：', e && e.message); }
  }

  function setQuality(q) {
    st.quality = q || '';
    if (!inst || !q) return;
    try { inst.setQuality(q); } catch (e) { log('setQuality 失败：', e && e.message); }
  }

  /* ---------------- 挂载 ---------------- */

  async function mount(opts) {
    opts = opts || {};
    var my = ++token;
    var id = String(opts.id || '');
    var dir = String(opts.dir || '');
    var size = Number(opts.pkgSize) || 0;
    var name = baseName(opts.pkgPath) || 'scene.pkg';
    st.id = id;

    destroyInstance();                       // 换壁纸：先收掉旧实例

    if (!dir) { setStatus('idle'); return { ok: false, reason: 'no-dir' }; }
    if (size > MAX_AUTO_BYTES) {
      setStatus('too-big', '场景包 ' + fmtMB(size) + '，超过自动加载上限 ' + fmtMB(MAX_AUTO_BYTES));
      return { ok: false, reason: 'too-big', size: size };
    }
    if (failed[id] && !opts.force) {
      setStatus('failed', failed[id]);
      return { ok: false, reason: 'failed', error: failed[id] };
    }
    var host = ensureHost();
    if (!host) { setStatus('failed', '找不到背景容器 #bg'); return { ok: false, reason: 'no-host' }; }
    host.style.opacity = '0';
    st.progress = 0;
    st.fit = normalizeFit(opts.fit || 'cover');
    st.fps = Math.max(12, Math.min(60, Number(opts.fps) || DEFAULT_FPS));
    st.quality = opts.quality || '';
    setStatus('loading');

    ctl = new AbortController();
    var signal = ctl.signal;
    var t0 = nowMs();

    try {
      var W = await loadEngine(30000);
      if (my !== token) return { ok: false, reason: 'stale' };

      var bytesP = null;
      var projP = null;
      var source = {
        key: 'we:' + (id || dir),
        scenePkg: function () {
          if (!bytesP) {
            bytesP = (async function () {
              var t = nowMs();
              try {
                var got = await fetchWhole(fileUrlOf(opts.pkgPath), signal);
                log('scene.pkg 走 fetch：' + fmtMB(got.byteLength) + ' / ' + Math.round(nowMs() - t) + 'ms');
                return got;
              } catch (e) {
                if (signal.aborted) throw e;
                log('scene.pkg fetch 失败（' + (e && e.message) + '），改走 PowerShell 桥');
              }
              var bytes = await bridgeWhole(dir, name, size, signal, function (p) {
                if (my !== token) return;
                st.progress = p;
                emit();
              });
              log('scene.pkg 走桥：' + fmtMB(bytes.byteLength) + ' / ' + Math.round(nowMs() - t) + 'ms');
              if (my !== token) throw new Error('已取消');
              return bytes;
            })();
          }
          return bytesP;
        },
        project: function () {
          if (!projP) {
            projP = projectJson(dir, opts.projectPath, signal).catch(function (e) {
              if (signal.aborted) throw e;
              return null;
            });
          }
          return projP;
        },
        dispose: function () { bytesP = null; projP = null; }
      };

      var options = {
        source: source,
        fit: st.fit,
        renderDpr: 0,                 // 跟 devicePixelRatio，引擎内部封顶 4096
        fps: st.fps,
        // 声音由下面的宿主播放器负责：引擎只播第一首、播完即止，还认死 volume>0
        volume: USE_ENGINE_AUDIO ? clamp01(audioSt.volume) : 0,
        autoplay: true,
        scripts: !!opts.allowScripts, // 与宿主同源，默认不给执行权
        autoQuality: true,
        bake: true,
        mountTimeoutMs: 30000,
        debugHooks: false,
        onReady: function () {
          if (my !== token) return;
          st.progress = 1;
          st.mounted = true;
          applyLookTo(host, opts.look || lastLook || null);
          setStatus('ready');
          log('场景已上屏：' + id + ' / ' + Math.round(nowMs() - t0) + 'ms');
        },
        onError: function (e) {
          if (my !== token) return;
          var msg = (e && e.message) ? e.message : String(e);
          failed[id] = msg;
          setStatus('failed', msg);
        }
      };
      if (opts.properties && typeof opts.properties === 'object' && !Array.isArray(opts.properties)) {
        options.properties = opts.properties;
      }

      var it = await W.mount(host, options);
      if (my !== token) {
        try { it.destroy(); } catch (e) { /* 忽略 */ }
        return { ok: false, reason: 'stale' };
      }
      inst = it;
      st.mounted = true;
      if (!st.fps) st.fps = DEFAULT_FPS;
      if (st.status !== 'ready') {
        // 某些包 onReady 与环境首帧同拍，兜底补一次
        applyLookTo(host, opts.look || null);
        setStatus('ready');
      }
      return { ok: true, ms: Math.round(nowMs() - t0) };
    } catch (e) {
      var msg = (e && e.message) ? e.message : String(e);
      if (my !== token) return { ok: false, reason: 'stale', error: msg };
      failed[id] = msg;
      destroyInstance();
      clearHost();
      setStatus('failed', msg);
      log('挂载失败：' + msg);
      return { ok: false, reason: 'error', error: msg };
    }
  }

  /* 窗口切走时让引擎歇着（省 GPU），回来再接着跑 */
  document.addEventListener('visibilitychange', function () {
    if (!inst) return;
    if (document.hidden) pause(); else resume();
  });

  window.SceneBG = {
    version: '1.1.0',
    engine: 'webwallgl 3.2.0 (MIT)',
    MAX_AUTO_BYTES: MAX_AUTO_BYTES,
    available: function () { return !!(window.WebWallGL && typeof window.WebWallGL.mount === 'function'); },
    warmup: function () { return loadEngine(30000).then(function () { return true; }, function () { return false; }); },
    mount: mount,
    unmount: unmount,
    pause: pause,
    resume: resume,
    setLook: setLook,
    setFit: setFit,
    setFps: setFps,
    setQuality: setQuality,
    state: state,
    // 壁纸声音（宿主播放器）：场景自带音乐、图片/GIF/网页壁纸的附加音乐
    audioScene: audioScene,
    audioFile: audioFile,
    audioStop: audioStop,
    audioSetEnabled: audioSetEnabled,
    audioSetVolume: audioSetVolume,
    audioPause: audioPauseAll,
    audioState: audioState,
    forget: function (id) { if (id) delete failed[id]; else failed = Object.create(null); }
  };

  log('scene-bg.js 就绪（engine=' + ENGINE_SRC + '，上限 ' + MAX_AUTO_BYTES / 1048576 + 'MB）');
})();
