/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Runs at document start in the page's main frame. Defines a minimal `navigator.xr` so pages can feature-detect
// WebXR, and loads the full layer (WebXRLayer.js, evaluated by the app) on the first `requestSession`.
// `__WEBXR_SUPPORTED__` is replaced by the app with `true` or `false`.
(function () {
  "use strict";

  const supported = __WEBXR_SUPPORTED__;
  const placeholderClasses = [
    "XRSession", "XRRenderState", "XRFrame", "XRSpace", "XRReferenceSpace", "XRBoundedReferenceSpace",
    "XRView", "XRViewport", "XRRigidTransform", "XRPose", "XRViewerPose", "XRInputSource",
    "XRInputSourceArray", "XRWebGLLayer", "XRSessionEvent", "XRInputSourceEvent",
    "XRInputSourcesChangeEvent", "XRReferenceSpaceEvent", "XRSystem", "XRWebGLBinding", "XRCamera", "XRRay",
    "XRHitTestSource", "XRTransientInputHitTestSource", "XRHitTestResult", "XRTransientInputHitTestResult",
    "XRAnchor", "XRAnchorSet", "XRPlane", "XRPlaneSet", "XRLightProbe", "XRLightEstimate", "XRDepthInformation",
    "XRCPUDepthInformation", "XRImageTrackingResult"
  ];
  const installed = [];
  const listeners = [];
  let deviceChangeHandler = null;
  let loading = null;

  const illegalConstructor = function () {
    throw new TypeError("Illegal constructor");
  };

  const notSupported = () => new DOMException("WebXR is not supported on this device", "NotSupportedError");

  const loadPolyfill = () => {
    if (loading) { return loading; }
    loading = new Promise((resolve, reject) => {
      window.__webxrBrowserPolyfillLoaded = (ok) => {
        delete window.__webxrBrowserPolyfillLoaded;
        if (ok && navigator.xr && navigator.xr !== stub) {
          for (const [type, listener, options] of listeners) {
            navigator.xr.addEventListener(type, listener, options);
          }
          if (deviceChangeHandler) { navigator.xr.ondevicechange = deviceChangeHandler; }
          resolve(navigator.xr);
        } else {
          reject(notSupported());
        }
      };
      uninstall();
      window.webkit.messageHandlers.xrLoadPolyfill.postMessage({});
    });
    return loading;
  };

  const stub = {
    isSessionSupported(mode) {
      return Promise.resolve(mode === "inline" || (supported && mode === "immersive-ar"));
    },
    requestSession(mode, options) {
      if (!supported) { return Promise.reject(notSupported()); }
      return loadPolyfill().then((xr) => xr.requestSession(mode, options));
    },
    addEventListener(type, listener, options) {
      listeners.push([type, listener, options]);
    },
    removeEventListener(type, listener) {
      const index = listeners.findIndex(([t, l]) => t === type && l === listener);
      if (index !== -1) { listeners.splice(index, 1); }
    },
    dispatchEvent() {
      return false;
    },
    get ondevicechange() { return deviceChangeHandler; },
    set ondevicechange(handler) { deviceChangeHandler = handler; }
  };

  const install = () => {
    for (const name of placeholderClasses) {
      if (window[name] !== undefined) { continue; }
      Object.defineProperty(window, name, { value: illegalConstructor, configurable: true, writable: true });
      installed.push(name);
    }
    Object.defineProperty(navigator, "xr", { value: stub, configurable: true });
  };

  // Clears the way for the layer, and hides a native implementation too.
  const uninstall = () => {
    for (const name of installed) { delete window[name]; }
    delete navigator.xr;
    if ("xr" in navigator) { delete Navigator.prototype.xr; }
  };

  install();
})();
