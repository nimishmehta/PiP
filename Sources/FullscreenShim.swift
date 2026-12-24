// Replaces the page's Fullscreen API so "full screen" fills the PiP window, not the display.
// Native element fullscreen is switched off in the web view configuration. This script supplies
// the same API, but pins the requested element over the page instead. A player inside an iframe
// asks its parent page to pin the iframe too, provided the page allows that iframe fullscreen.

enum FullscreenShim {
    static let source = #"""
    (() => {
      const TAG = '__pipFullscreen';
      let current = null, pinnedFrame = null, saved = [];

      const set = (el, props) => {
        for (const [k, v] of Object.entries(props)) {
          saved.push([el, k, el.style.getPropertyValue(k), el.style.getPropertyPriority(k)]);
          el.style.setProperty(k, v, 'important');
        }
      };
      const parentOf = el => el.parentElement || (el.getRootNode() && el.getRootNode().host) || null;

      const pin = el => {
        set(el, { position: 'fixed', top: '0', left: '0', right: 'auto', bottom: 'auto',
                  width: '100vw', height: '100vh', 'min-width': '0', 'min-height': '0',
                  'max-width': 'none', 'max-height': 'none', margin: '0', border: '0',
                  transform: 'none', 'z-index': '2147483647', 'background-color': '#000' });
        if (el instanceof HTMLVideoElement) set(el, { 'object-fit': 'contain' });
        // These properties on an ancestor would trap a fixed element inside it
        for (let p = parentOf(el); p; p = parentOf(p)) {
          set(p, { transform: 'none', filter: 'none', perspective: 'none', contain: 'none',
                   'backdrop-filter': 'none', 'will-change': 'auto', 'container-type': 'normal',
                   'clip-path': 'none' });
          if (p !== document.body && p !== document.documentElement) set(p, { 'z-index': '2147483647' });
        }
        if (document.documentElement) set(document.documentElement, { overflow: 'hidden' });
      };
      const unpin = () => {
        for (const [el, k, v, prio] of saved.reverse()) {
          if (v) el.style.setProperty(k, v, prio); else el.style.removeProperty(k);
        }
        saved = [];
      };
      const tellParent = action => {
        if (window.parent !== window) window.parent.postMessage({ [TAG]: action }, '*');
      };
      const announce = el => {
        const target = el && el.isConnected ? el : document;
        for (const type of ['fullscreenchange', 'webkitfullscreenchange']) {
          target.dispatchEvent(new Event(type, { bubbles: true, composed: true }));
        }
        window.dispatchEvent(new Event('resize'));
      };

      const enter = el => {
        if (current === el) return Promise.resolve();
        if (navigator.userActivation && !navigator.userActivation.isActive) {
          return Promise.reject(new TypeError('Fullscreen needs a user gesture'));
        }
        unpin();
        current = el;
        pin(el);
        tellParent('enter');
        return new Promise(done => requestAnimationFrame(() => { announce(el); done(); }));
      };
      const exit = () => {
        const el = current, frame = pinnedFrame;
        if (!el && !frame) return Promise.resolve();
        current = pinnedFrame = null;
        unpin();
        tellParent('exit');
        if (frame && frame.contentWindow) frame.contentWindow.postMessage({ [TAG]: 'exited' }, '*');
        return new Promise(done => requestAnimationFrame(() => { announce(el || frame); done(); }));
      };

      window.addEventListener('message', e => {
        const action = e.data && typeof e.data === 'object' && e.data[TAG];
        if (!action) return;
        e.stopImmediatePropagation();
        if (action === 'exited') {
          if (e.source === window.parent) exit();
          return;
        }
        const frame = [...document.querySelectorAll('iframe')].find(f => f.contentWindow === e.source);
        if (!frame) return;
        if (action === 'enter' && (frame.allowFullscreen || /fullscreen/.test(frame.allow || ''))) {
          unpin();
          current = pinnedFrame = frame;
          pin(frame);
          tellParent('enter');
          announce(frame);
        } else if (action === 'exit' && pinnedFrame === frame) {
          current = pinnedFrame = null;
          unpin();
          tellParent('exit');
          announce(frame);
        }
      }, true);

      window.addEventListener('keydown', e => {
        if (e.key === 'Escape' && current) { e.preventDefault(); e.stopImmediatePropagation(); exit(); }
      }, true);

      const method = (proto, names, fn) => names.forEach(n =>
        Object.defineProperty(proto, n, { configurable: true, writable: true, value: fn }));
      const getter = (proto, names, fn) => names.forEach(n =>
        Object.defineProperty(proto, n, { configurable: true, get: fn }));

      method(Element.prototype,
        ['requestFullscreen', 'webkitRequestFullscreen', 'webkitRequestFullScreen'],
        function () { return enter(this); });
      method(Document.prototype,
        ['exitFullscreen', 'webkitExitFullscreen', 'webkitCancelFullScreen'],
        () => exit());
      getter(Document.prototype,
        ['fullscreenElement', 'webkitFullscreenElement', 'webkitCurrentFullScreenElement'], () => current);
      getter(Document.prototype, ['fullscreenEnabled', 'webkitFullscreenEnabled'], () => true);
      getter(Document.prototype, ['fullscreen', 'webkitIsFullScreen'], () => !!current);

      const video = HTMLVideoElement.prototype;
      method(video, ['webkitEnterFullscreen', 'webkitEnterFullScreen'], function () { enter(this); });
      method(video, ['webkitExitFullscreen', 'webkitExitFullScreen'], () => { exit(); });
      getter(video, ['webkitSupportsFullscreen'], () => true);
      getter(video, ['webkitDisplayingFullscreen'], function () { return current === this; });
    })();
    """#
}
