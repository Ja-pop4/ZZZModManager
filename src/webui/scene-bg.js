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
        volume: 0,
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
    version: '1.0.0',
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
    forget: function (id) { if (id) delete failed[id]; else failed = Object.create(null); }
  };

  log('scene-bg.js 就绪（engine=' + ENGINE_SRC + '，上限 ' + MAX_AUTO_BYTES / 1048576 + 'MB）');
})();
