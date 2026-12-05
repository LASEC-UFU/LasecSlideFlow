// Compiles a dart2wasm-generated main module from `source` which can then
// instantiatable via the `instantiate` method.
//
// `source` needs to be a `Response` object (or promise thereof) e.g. created
// via the `fetch()` JS API.
export async function compileStreaming(source) {
  const builtins = {builtins: ['js-string']};
  return new CompiledApp(
      await WebAssembly.compileStreaming(source, builtins), builtins);
}

// Compiles a dart2wasm-generated wasm modules from `bytes` which is then
// instantiatable via the `instantiate` method.
export async function compile(bytes) {
  const builtins = {builtins: ['js-string']};
  return new CompiledApp(await WebAssembly.compile(bytes, builtins), builtins);
}

// DEPRECATED: Please use `compile` or `compileStreaming` to get a compiled app,
// use `instantiate` method to get an instantiated app and then call
// `invokeMain` to invoke the main function.
export async function instantiate(modulePromise, importObjectPromise) {
  var moduleOrCompiledApp = await modulePromise;
  if (!(moduleOrCompiledApp instanceof CompiledApp)) {
    moduleOrCompiledApp = new CompiledApp(moduleOrCompiledApp);
  }
  const instantiatedApp = await moduleOrCompiledApp.instantiate(await importObjectPromise);
  return instantiatedApp.instantiatedModule;
}

// DEPRECATED: Please use `compile` or `compileStreaming` to get a compiled app,
// use `instantiate` method to get an instantiated app and then call
// `invokeMain` to invoke the main function.
export const invoke = (moduleInstance, ...args) => {
  moduleInstance.exports.$invokeMain(args);
}

class CompiledApp {
  constructor(module, builtins) {
    this.module = module;
    this.builtins = builtins;
  }

  // The second argument is an options object containing:
  // `loadDeferredModules` is a JS function that takes an array of module names
  //   matching wasm files produced by the dart2wasm compiler. It also takes a
  //   callback that should be invoked for each loaded module with 2 arugments:
  //   (1) the module name, (2) the loaded module in a format supported by
  //   `WebAssembly.compile` or `WebAssembly.compileStreaming`. The callback
  //   returns a Promise that resolves when the module is instantiated.
  //   loadDeferredModules should return a Promise that resolves when all the
  //   modules have been loaded and the callback promises have resolved.
  // `loadDeferredId` is a JS function that takes load ID produced by the
  //   compiler when the `load-ids` option is passed. Each load ID maps to one
  //   or more wasm files as specified in the emitted JSON file. It also takes a
  //   callback that should be invoked for each loaded module with 2 arugments:
  //   (1) the module name, (2) the loaded module in a format supported by
  //   `WebAssembly.compile` or `WebAssembly.compileStreaming`. The callback
  //   returns a Promise that resolves when the module is instantiated.
  //   loadDeferredModules should return a Promise that resolves when all the
  //   modules have been loaded and the callback promises have resolved.
  // `loadDynamicModule` is a JS function that takes two string names matching,
  //   in order, a wasm file produced by the dart2wasm compiler during dynamic
  //   module compilation and a corresponding js file produced by the same
  //   compilation. It also takes a callback that should be invoked with the
  //   loaded module in a format supported by `WebAssembly.compile` or
  //   `WebAssembly.compileStreaming` and the result of using the JS 'import'
  //   API on the js file path. It should return a Promise that resolves when
  //   all the modules have been loaded and the callback promises have resolved.
  async instantiate(additionalImports,
      {loadDeferredModules, loadDynamicModule, loadDeferredId} = {}) {
    let dartInstance;

    // Prints to the console
    function printToConsole(value) {
      if (typeof dartPrint == "function") {
        dartPrint(value);
        return;
      }
      if (typeof console == "object" && typeof console.log != "undefined") {
        console.log(value);
        return;
      }
      if (typeof print == "function") {
        print(value);
        return;
      }

      throw "Unable to print message: " + value;
    }

    // A special symbol attached to functions that wrap Dart functions.
    const jsWrappedDartFunctionSymbol = Symbol("JSWrappedDartFunction");

    function finalizeWrapper(dartFunction, wrapped) {
      wrapped.dartFunction = dartFunction;
      wrapped[jsWrappedDartFunctionSymbol] = true;
      return wrapped;
    }

    // Imports
    const dart2wasm = {
            _1: (decoder, codeUnits) => decoder.decode(codeUnits),
      _2: () => new TextDecoder("utf-8", {fatal: true}),
      _3: () => new TextDecoder("utf-8", {fatal: false}),
      _4: (s) => +s,
      _5: x0 => new Uint8Array(x0),
      _6: (x0,x1,x2) => x0.set(x1,x2),
      _7: (x0,x1) => x0.transferFromImageBitmap(x1),
      _8: x0 => x0.arrayBuffer(),
      _9: (x0,x1,x2) => x0.slice(x1,x2),
      _10: (x0,x1) => x0.decode(x1),
      _11: (x0,x1) => x0.segment(x1),
      _12: () => new TextDecoder(),
      _14: x0 => x0.buffer,
      _15: x0 => x0.wasmMemory,
      _16: () => globalThis.window._flutter_skwasmInstance,
      _17: x0 => x0.rasterStartMilliseconds,
      _18: x0 => x0.rasterEndMilliseconds,
      _19: x0 => x0.imageBitmaps,
      _135: (x0,x1) => x0.appendChild(x1),
      _166: (x0,x1,x2) => x0.addEventListener(x1,x2),
      _167: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      _168: (x0,x1) => new OffscreenCanvas(x0,x1),
      _169: x0 => x0.remove(),
      _170: (x0,x1) => x0.append(x1),
      _172: x0 => x0.unlock(),
      _173: x0 => x0.getReader(),
      _174: (x0,x1) => x0.item(x1),
      _175: x0 => x0.next(),
      _176: x0 => x0.now(),
      _177: (x0,x1) => x0.revokeObjectURL(x1),
      _178: x0 => x0.close(),
      _179: (x0,x1,x2,x3,x4) => ({type: x0,data: x1,premultiplyAlpha: x2,colorSpaceConversion: x3,preferAnimation: x4}),
      _180: x0 => new window.ImageDecoder(x0),
      _181: (x0,x1) => ({frameIndex: x0,completeFramesOnly: x1}),
      _182: (x0,x1) => x0.decode(x1),
      _183: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._183(f,arguments.length,x0) }),
      _184: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      _186: (x0,x1) => x0.getModifierState(x1),
      _187: x0 => x0.preventDefault(),
      _188: x0 => x0.stopPropagation(),
      _189: (x0,x1) => x0.removeProperty(x1),
      _190: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._190(f,arguments.length,x0) }),
      _191: x0 => new window.FinalizationRegistry(x0),
      _192: (x0,x1,x2,x3) => x0.register(x1,x2,x3),
      _194: (x0,x1) => x0.unregister(x1),
      _195: (x0,x1) => x0.prepend(x1),
      _196: x0 => new Intl.Locale(x0),
      _197: (x0,x1) => x0.observe(x1),
      _198: x0 => x0.disconnect(),
      _199: (x0,x1) => x0.getAttribute(x1),
      _200: (x0,x1) => x0.contains(x1),
      _201: (x0,x1) => x0.querySelector(x1),
      _202: (x0,x1) => x0.matchMedia(x1),
      _203: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._203(f,arguments.length,x0) }),
      _204: (x0,x1,x2) => x0.call(x1,x2),
      _205: x0 => x0.blur(),
      _206: x0 => x0.hasFocus(),
      _207: (x0,x1) => x0.removeAttribute(x1),
      _208: (x0,x1,x2) => x0.insertBefore(x1,x2),
      _209: (x0,x1) => x0.hasAttribute(x1),
      _210: (x0,x1) => x0.getModifierState(x1),
      _211: (x0,x1) => x0.createTextNode(x1),
      _212: x0 => x0.getBoundingClientRect(),
      _213: (x0,x1) => x0.replaceWith(x1),
      _214: (x0,x1) => x0.contains(x1),
      _215: (x0,x1) => x0.closest(x1),
      _653: x0 => new Uint8Array(x0),
      _656: () => globalThis.window.flutterConfiguration,
      _658: x0 => x0.assetBase,
      _663: x0 => x0.canvasKitMaximumSurfaces,
      _664: x0 => x0.debugShowSemanticsNodes,
      _665: x0 => x0.hostElement,
      _666: x0 => x0.multiViewEnabled,
      _667: x0 => x0.nonce,
      _669: x0 => x0.fontFallbackBaseUrl,
      _679: x0 => x0.console,
      _680: x0 => x0.devicePixelRatio,
      _681: x0 => x0.document,
      _682: x0 => x0.history,
      _683: x0 => x0.innerHeight,
      _684: x0 => x0.innerWidth,
      _685: x0 => x0.location,
      _686: x0 => x0.navigator,
      _687: x0 => x0.visualViewport,
      _688: x0 => x0.performance,
      _689: x0 => x0.parent,
      _691: x0 => x0.URL,
      _693: (x0,x1) => x0.getComputedStyle(x1),
      _694: x0 => x0.screen,
      _695: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._695(f,arguments.length,x0) }),
      _696: (x0,x1) => x0.requestAnimationFrame(x1),
      _700: (x0,x1) => x0.warn(x1),
      _702: (x0,x1) => x0.debug(x1),
      _703: x0 => globalThis.parseFloat(x0),
      _704: () => globalThis.window,
      _705: () => globalThis.Intl,
      _706: () => globalThis.Symbol,
      _707: (x0,x1,x2,x3,x4) => globalThis.createImageBitmap(x0,x1,x2,x3,x4),
      _709: x0 => x0.clipboard,
      _710: x0 => x0.maxTouchPoints,
      _711: x0 => x0.vendor,
      _712: x0 => x0.language,
      _713: x0 => x0.platform,
      _714: x0 => x0.userAgent,
      _715: (x0,x1) => x0.vibrate(x1),
      _716: x0 => x0.languages,
      _717: x0 => x0.documentElement,
      _718: (x0,x1) => x0.querySelector(x1),
      _719: (x0,x1) => x0.querySelectorAll(x1),
      _721: (x0,x1) => x0.createElement(x1),
      _724: (x0,x1) => x0.createEvent(x1),
      _725: x0 => x0.activeElement,
      _728: x0 => x0.head,
      _729: x0 => x0.body,
      _731: (x0,x1) => { x0.title = x1 },
      _734: x0 => x0.visibilityState,
      _735: () => globalThis.document,
      _736: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._736(f,arguments.length,x0) }),
      _737: (x0,x1) => x0.dispatchEvent(x1),
      _745: x0 => x0.target,
      _747: x0 => x0.timeStamp,
      _748: x0 => x0.type,
      _750: (x0,x1,x2,x3) => x0.initEvent(x1,x2,x3),
      _757: x0 => x0.firstChild,
      _761: x0 => x0.parentElement,
      _763: (x0,x1) => { x0.textContent = x1 },
      _764: x0 => x0.parentNode,
      _765: x0 => x0.nextSibling,
      _766: (x0,x1) => x0.removeChild(x1),
      _767: x0 => x0.isConnected,
      _775: x0 => x0.clientHeight,
      _776: x0 => x0.clientWidth,
      _777: x0 => x0.offsetHeight,
      _778: x0 => x0.offsetWidth,
      _779: x0 => x0.id,
      _780: (x0,x1) => { x0.id = x1 },
      _783: (x0,x1) => { x0.spellcheck = x1 },
      _784: x0 => x0.tagName,
      _785: x0 => x0.style,
      _787: (x0,x1) => x0.querySelectorAll(x1),
      _788: (x0,x1,x2) => x0.setAttribute(x1,x2),
      _789: x0 => x0.tabIndex,
      _790: (x0,x1) => { x0.tabIndex = x1 },
      _791: (x0,x1) => x0.focus(x1),
      _792: x0 => x0.scrollTop,
      _793: (x0,x1) => { x0.scrollTop = x1 },
      _794: (x0,x1) => { x0.scrollLeft = x1 },
      _795: x0 => x0.scrollLeft,
      _796: x0 => x0.classList,
      _797: (x0,x1) => x0.scrollIntoView(x1),
      _800: (x0,x1) => { x0.className = x1 },
      _802: (x0,x1) => x0.getElementsByClassName(x1),
      _803: x0 => x0.click(),
      _804: (x0,x1) => x0.attachShadow(x1),
      _807: x0 => x0.computedStyleMap(),
      _808: (x0,x1) => x0.get(x1),
      _814: (x0,x1) => x0.getPropertyValue(x1),
      _815: (x0,x1,x2,x3) => x0.setProperty(x1,x2,x3),
      _816: x0 => x0.offsetLeft,
      _817: x0 => x0.offsetTop,
      _818: x0 => x0.offsetParent,
      _820: (x0,x1) => { x0.name = x1 },
      _821: x0 => x0.content,
      _822: (x0,x1) => { x0.content = x1 },
      _826: (x0,x1) => { x0.src = x1 },
      _827: x0 => x0.naturalWidth,
      _828: x0 => x0.naturalHeight,
      _832: (x0,x1) => { x0.crossOrigin = x1 },
      _834: (x0,x1) => { x0.decoding = x1 },
      _835: x0 => x0.decode(),
      _840: (x0,x1) => { x0.nonce = x1 },
      _845: (x0,x1) => { x0.width = x1 },
      _847: (x0,x1) => { x0.height = x1 },
      _850: (x0,x1) => x0.getContext(x1),
      _918: x0 => x0.width,
      _919: x0 => x0.height,
      _921: (x0,x1) => x0.fetch(x1),
      _922: x0 => x0.status,
      _924: x0 => x0.body,
      _925: x0 => x0.arrayBuffer(),
      _928: x0 => x0.read(),
      _929: x0 => x0.value,
      _930: x0 => x0.done,
      _937: x0 => x0.name,
      _938: x0 => x0.x,
      _939: x0 => x0.y,
      _942: x0 => x0.top,
      _943: x0 => x0.right,
      _944: x0 => x0.bottom,
      _945: x0 => x0.left,
      _955: x0 => x0.height,
      _956: x0 => x0.width,
      _957: x0 => x0.scale,
      _958: (x0,x1) => { x0.value = x1 },
      _961: (x0,x1) => { x0.placeholder = x1 },
      _963: (x0,x1) => { x0.name = x1 },
      _964: x0 => x0.selectionDirection,
      _965: x0 => x0.selectionStart,
      _966: x0 => x0.selectionEnd,
      _969: x0 => x0.value,
      _971: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      _972: x0 => x0.readText(),
      _973: (x0,x1) => x0.writeText(x1),
      _975: x0 => x0.altKey,
      _976: x0 => x0.code,
      _977: x0 => x0.ctrlKey,
      _978: x0 => x0.key,
      _979: x0 => x0.keyCode,
      _980: x0 => x0.location,
      _981: x0 => x0.metaKey,
      _982: x0 => x0.repeat,
      _983: x0 => x0.shiftKey,
      _984: x0 => x0.isComposing,
      _986: x0 => x0.state,
      _987: (x0,x1) => x0.go(x1),
      _989: (x0,x1,x2,x3) => x0.pushState(x1,x2,x3),
      _990: (x0,x1,x2,x3) => x0.replaceState(x1,x2,x3),
      _991: x0 => x0.pathname,
      _992: x0 => x0.search,
      _993: x0 => x0.hash,
      _997: x0 => x0.state,
      _1000: (x0,x1) => x0.createObjectURL(x1),
      _1002: x0 => new Blob(x0),
      _1012: x0 => x0.matches,
      _1016: x0 => x0.matches,
      _1020: x0 => x0.relatedTarget,
      _1022: x0 => x0.clientX,
      _1023: x0 => x0.clientY,
      _1024: x0 => x0.offsetX,
      _1025: x0 => x0.offsetY,
      _1028: x0 => x0.button,
      _1029: x0 => x0.buttons,
      _1030: x0 => x0.ctrlKey,
      _1034: x0 => x0.pointerId,
      _1035: x0 => x0.pointerType,
      _1036: x0 => x0.pressure,
      _1037: x0 => x0.tiltX,
      _1038: x0 => x0.tiltY,
      _1039: x0 => x0.getCoalescedEvents(),
      _1042: x0 => x0.deltaX,
      _1043: x0 => x0.deltaY,
      _1044: x0 => x0.wheelDeltaX,
      _1045: x0 => x0.wheelDeltaY,
      _1046: x0 => x0.deltaMode,
      _1053: x0 => x0.changedTouches,
      _1056: x0 => x0.clientX,
      _1057: x0 => x0.clientY,
      _1060: x0 => x0.data,
      _1063: (x0,x1) => { x0.disabled = x1 },
      _1065: (x0,x1) => { x0.type = x1 },
      _1066: (x0,x1) => { x0.max = x1 },
      _1067: (x0,x1) => { x0.min = x1 },
      _1068: x0 => x0.value,
      _1069: (x0,x1) => { x0.value = x1 },
      _1070: x0 => x0.disabled,
      _1071: (x0,x1) => { x0.disabled = x1 },
      _1073: (x0,x1) => { x0.placeholder = x1 },
      _1075: (x0,x1) => { x0.name = x1 },
      _1076: (x0,x1) => { x0.autocomplete = x1 },
      _1078: x0 => x0.selectionDirection,
      _1079: x0 => x0.selectionStart,
      _1081: x0 => x0.selectionEnd,
      _1084: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      _1085: (x0,x1) => x0.add(x1),
      _1087: (x0,x1) => { x0.noValidate = x1 },
      _1088: (x0,x1) => { x0.method = x1 },
      _1089: (x0,x1) => { x0.action = x1 },
      _1095: (x0,x1) => x0.getContext(x1),
      _1097: x0 => x0.convertToBlob(),
      _1114: x0 => x0.orientation,
      _1115: x0 => x0.width,
      _1116: x0 => x0.height,
      _1117: (x0,x1) => x0.lock(x1),
      _1136: x0 => new ResizeObserver(x0),
      _1139: (module,f) => finalizeWrapper(f, function(x0,x1) { return module.exports._1139(f,arguments.length,x0,x1) }),
      _1147: x0 => x0.length,
      _1148: x0 => x0.iterator,
      _1149: x0 => x0.Segmenter,
      _1150: x0 => x0.v8BreakIterator,
      _1151: (x0,x1) => new Intl.Segmenter(x0,x1),
      _1154: x0 => x0.language,
      _1155: x0 => x0.script,
      _1156: x0 => x0.region,
      _1174: x0 => x0.done,
      _1175: x0 => x0.value,
      _1176: x0 => x0.index,
      _1180: (x0,x1) => new Intl.v8BreakIterator(x0,x1),
      _1181: (x0,x1) => x0.adoptText(x1),
      _1182: x0 => x0.first(),
      _1183: x0 => x0.next(),
      _1184: x0 => x0.current(),
      _1186: () => globalThis.window.FinalizationRegistry,
      _1197: x0 => x0.hostElement,
      _1198: x0 => x0.viewConstraints,
      _1201: x0 => x0.maxHeight,
      _1202: x0 => x0.maxWidth,
      _1203: x0 => x0.minHeight,
      _1204: x0 => x0.minWidth,
      _1205: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1205(f,arguments.length,x0) }),
      _1206: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1206(f,arguments.length,x0) }),
      _1207: (x0,x1) => ({addView: x0,removeView: x1}),
      _1210: x0 => x0.loader,
      _1211: () => globalThis._flutter,
      _1212: (x0,x1) => x0.didCreateEngineInitializer(x1),
      _1213: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1213(f,arguments.length,x0) }),
      _1214: (module,f) => finalizeWrapper(f, function() { return module.exports._1214(f,arguments.length) }),
      _1215: (x0,x1) => ({initializeEngine: x0,autoStart: x1}),
      _1218: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1218(f,arguments.length,x0) }),
      _1219: x0 => ({runApp: x0}),
      _1221: (module,f) => finalizeWrapper(f, function(x0,x1) { return module.exports._1221(f,arguments.length,x0,x1) }),
      _1222: x0 => new Promise(x0),
      _1223: x0 => x0.length,
      _1224: () => globalThis.window.ImageDecoder,
      _1225: x0 => x0.tracks,
      _1227: x0 => x0.completed,
      _1229: x0 => x0.image,
      _1235: x0 => x0.displayWidth,
      _1236: x0 => x0.displayHeight,
      _1237: x0 => x0.duration,
      _1240: x0 => x0.ready,
      _1241: x0 => x0.selectedTrack,
      _1242: x0 => x0.repetitionCount,
      _1243: x0 => x0.frameCount,
      _1285: (x0,x1) => x0.createElement(x1),
      _1286: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1286(f,arguments.length,x0) }),
      _1287: (x0,x1,x2) => x0.addEventListener(x1,x2),
      _1288: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      _1289: x0 => x0.exitFullscreen(),
      _1290: x0 => x0.requestFullscreen(),
      _1291: (module,f) => finalizeWrapper(f, function(x0,x1,x2) { return module.exports._1291(f,arguments.length,x0,x1,x2) }),
      _1292: (x0,x1) => x0.append(x1),
      _1294: x0 => x0.remove(),
      _1295: (x0,x1,x2) => x0.setAttribute(x1,x2),
      _1296: (x0,x1) => x0.removeAttribute(x1),
      _1298: (x0,x1) => x0.getResponseHeader(x1),
      _1321: (x0,x1) => x0.item(x1),
      _1324: (x0,x1) => { x0.csp = x1 },
      _1325: x0 => x0.csp,
      _1326: (x0,x1) => x0.getCookieExpirationDate(x1),
      _1332: (x0,x1) => x0.createElement(x1),
      _1338: (x0,x1,x2) => x0.addEventListener(x1,x2),
      _1339: x0 => x0.load(),
      _1340: x0 => x0.play(),
      _1341: x0 => x0.pause(),
      _1344: (x0,x1) => x0.start(x1),
      _1345: (x0,x1) => x0.end(x1),
      _1346: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      _1347: (x0,x1,x2,x3) => x0.removeEventListener(x1,x2,x3),
      _1352: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      _1353: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1353(f,arguments.length,x0) }),
      _1354: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1354(f,arguments.length,x0) }),
      _1355: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1355(f,arguments.length,x0) }),
      _1356: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1356(f,arguments.length,x0) }),
      _1357: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1357(f,arguments.length,x0) }),
      _1358: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1358(f,arguments.length,x0) }),
      _1359: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1359(f,arguments.length,x0) }),
      _1360: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1360(f,arguments.length,x0) }),
      _1361: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1361(f,arguments.length,x0) }),
      _1362: (x0,x1) => x0.setSinkId(x1),
      _1363: x0 => x0.decode(),
      _1364: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      _1365: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      _1366: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1366(f,arguments.length,x0) }),
      _1367: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1367(f,arguments.length,x0) }),
      _1368: x0 => x0.send(),
      _1369: () => new XMLHttpRequest(),
      _1370: (x0,x1) => x0.getItem(x1),
      _1371: (x0,x1) => x0.removeItem(x1),
      _1372: (x0,x1,x2) => x0.setItem(x1,x2),
      _1373: (x0,x1) => x0.querySelector(x1),
      _1374: (x0,x1) => x0.item(x1),
      _1375: () => new FileReader(),
      _1377: (x0,x1) => x0.readAsArrayBuffer(x1),
      _1378: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1378(f,arguments.length,x0) }),
      _1379: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1379(f,arguments.length,x0) }),
      _1380: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1380(f,arguments.length,x0) }),
      _1381: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1381(f,arguments.length,x0) }),
      _1382: (x0,x1) => x0.removeChild(x1),
      _1383: x0 => x0.click(),
      _1385: (x0,x1) => x0.key(x1),
      _1386: (x0,x1,x2,x3,x4,x5,x6,x7) => x0.unwrapKey(x1,x2,x3,x4,x5,x6,x7),
      _1387: (x0,x1,x2,x3,x4,x5) => x0.importKey(x1,x2,x3,x4,x5),
      _1388: (x0,x1,x2,x3) => x0.generateKey(x1,x2,x3),
      _1389: (x0,x1,x2,x3,x4) => x0.wrapKey(x1,x2,x3,x4),
      _1390: (x0,x1,x2) => x0.exportKey(x1,x2),
      _1391: (x0,x1) => x0.getRandomValues(x1),
      _1392: (x0,x1,x2,x3) => x0.encrypt(x1,x2,x3),
      _1396: Date.now,
      _1398: s => new Date(s * 1000).getTimezoneOffset() * 60,
      _1399: s => {
        if (!/^\s*[+-]?(?:Infinity|NaN|(?:\.\d+|\d+(?:\.\d*)?)(?:[eE][+-]?\d+)?)\s*$/.test(s)) {
          return NaN;
        }
        return parseFloat(s);
      },
      _1400: () => typeof dartUseDateNowForTicks !== "undefined",
      _1401: () => 1000 * performance.now(),
      _1402: () => Date.now(),
      _1403: () => {
        // On browsers return `globalThis.location.href`
        if (globalThis.location != null) {
          return globalThis.location.href;
        }
        return null;
      },
      _1404: () => {
        return typeof process != "undefined" &&
               Object.prototype.toString.call(process) == "[object process]" &&
               process.platform == "win32"
      },
      _1405: () => new WeakMap(),
      _1406: (map, o) => map.get(o),
      _1407: (map, o, v) => map.set(o, v),
      _1408: x0 => new WeakRef(x0),
      _1409: x0 => x0.deref(),
      _1416: () => globalThis.WeakRef,
      _1420: s => JSON.stringify(s),
      _1421: s => printToConsole(s),
      _1422: o => {
        if (o === null || o === undefined) return 0;
        if (typeof(o) === 'string') return 1;
        return 2;
      },
      _1423: (o, p, r) => o.replaceAll(p, () => r),
      _1424: (o, p, r) => o.replace(p, () => r),
      _1425: Function.prototype.call.bind(String.prototype.toLowerCase),
      _1426: s => s.toUpperCase(),
      _1427: s => s.trim(),
      _1428: s => s.trimLeft(),
      _1429: s => s.trimRight(),
      _1430: (string, times) => string.repeat(times),
      _1431: Function.prototype.call.bind(String.prototype.indexOf),
      _1432: (s, p, i) => s.lastIndexOf(p, i),
      _1433: (string, token) => string.split(token),
      _1434: Object.is,
      _1439: (o, c) => o instanceof c,
      _1440: o => Object.keys(o),
      _1442: (o) => {
        const typeofValue = typeof o;
        return (typeofValue === 'object') ||
            typeofValue === 'function';
      },
      _1443: (o,s,v) => o[s] = v,
      _1444: (o, a) => o + a,
      _1494: x0 => new Array(x0),
      _1496: x0 => x0.length,
      _1498: (x0,x1) => x0[x1],
      _1499: (x0,x1,x2) => { x0[x1] = x2 },
      _1502: (x0,x1,x2) => new DataView(x0,x1,x2),
      _1504: x0 => new Int8Array(x0),
      _1505: (x0,x1,x2) => new Uint8Array(x0,x1,x2),
      _1507: x0 => new Uint8ClampedArray(x0),
      _1509: x0 => new Int16Array(x0),
      _1511: x0 => new Uint16Array(x0),
      _1513: x0 => new Int32Array(x0),
      _1515: x0 => new Uint32Array(x0),
      _1517: x0 => new Float32Array(x0),
      _1519: x0 => new Float64Array(x0),
      _1539: (module,f) => finalizeWrapper(f, function(x0,x1) { return module.exports._1539(f,arguments.length,x0,x1) }),
      _1542: () => Symbol("jsBoxedDartObjectProperty"),
      _1543: x0 => x0.random(),
      _1544: (x0,x1) => x0.getRandomValues(x1),
      _1545: () => globalThis.crypto,
      _1546: () => globalThis.Math,
      _1548: () => globalThis.performance,
      _1549: () => globalThis.JSON,
      _1550: x0 => x0.measure,
      _1551: x0 => x0.mark,
      _1552: x0 => x0.clearMeasures,
      _1553: x0 => x0.clearMarks,
      _1554: (x0,x1,x2,x3) => x0.measure(x1,x2,x3),
      _1555: (x0,x1,x2) => x0.mark(x1,x2),
      _1556: x0 => x0.clearMeasures(),
      _1557: x0 => x0.clearMarks(),
      _1558: (x0,x1) => x0.parse(x1),
      _1559: (ms, c) =>
      setTimeout(() => dartInstance.exports.$invokeCallback(c),ms),
      _1560: (handle) => clearTimeout(handle),
      _1561: (ms, c) =>
      setInterval(() => dartInstance.exports.$invokeCallback(c), ms),
      _1562: (handle) => clearInterval(handle),
      _1563: (c) =>
      queueMicrotask(() => dartInstance.exports.$invokeCallback(c)),
      _1564: () => Date.now(),
      _1565: () => new Error().stack,
      _1566: (exn) => {
        let stackString = exn.toString();
        let frames = stackString.split('\n');
        let drop = 4;
        if (frames[0].startsWith('Error')) {
            drop += 1;
        }
        return frames.slice(drop).join('\n');
      },
      _1567: (s, m) => {
        try {
          return new RegExp(s, m);
        } catch (e) {
          return String(e);
        }
      },
      _1568: (x0,x1) => x0.exec(x1),
      _1569: (x0,x1) => x0.test(x1),
      _1570: x0 => x0.pop(),
      _1572: o => o === undefined,
      _1574: o => typeof o === 'function' && o[jsWrappedDartFunctionSymbol] === true,
      _1576: o => {
        const proto = Object.getPrototypeOf(o);
        return proto === Object.prototype || proto === null;
      },
      _1577: o => o instanceof RegExp,
      _1578: (l, r) => l === r,
      _1579: o => o,
      _1580: o => {
        if (o === undefined || o === null) return 0;
        if (typeof o === 'number') return 1;
        return 2;
      },
      _1581: o => o,
      _1582: o => {
        if (o === undefined || o === null) return 0;
        if (typeof o === 'boolean') return 1;
        return 2;
      },
      _1583: o => o,
      _1584: b => !!b,
      _1585: o => o.length,
      _1587: (o, i) => o[i],
      _1588: f => f.dartFunction,
      _1589: () => ({}),
      _1590: () => [],
      _1592: () => globalThis,
      _1593: (constructor, args) => {
        const factoryFunction = constructor.bind.apply(
            constructor, [null, ...args]);
        return new factoryFunction();
      },
      _1594: (o, p) => p in o,
      _1595: (o, p) => o[p],
      _1596: (o, p, v) => o[p] = v,
      _1597: (o, m, a) => o[m].apply(o, a),
      _1599: o => String(o),
      _1600: (p, s, f) => p.then(s, (e) => f(e, e === undefined)),
      _1601: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1601(f,arguments.length,x0) }),
      _1602: (module,f) => finalizeWrapper(f, function(x0,x1) { return module.exports._1602(f,arguments.length,x0,x1) }),
      _1603: o => {
        if (o === undefined) return 1;
        var type = typeof o;
        if (type === 'boolean') return 2;
        if (type === 'number') return 3;
        if (type === 'string') return 4;
        if (o instanceof Array) return 5;
        if (ArrayBuffer.isView(o)) {
          if (o instanceof Int8Array) return 6;
          if (o instanceof Uint8Array) return 7;
          if (o instanceof Uint8ClampedArray) return 8;
          if (o instanceof Int16Array) return 9;
          if (o instanceof Uint16Array) return 10;
          if (o instanceof Int32Array) return 11;
          if (o instanceof Uint32Array) return 12;
          if (o instanceof Float32Array) return 13;
          if (o instanceof Float64Array) return 14;
          if (o instanceof DataView) return 15;
        }
        if (o instanceof ArrayBuffer) return 16;
        // Feature check for `SharedArrayBuffer` before doing a type-check.
        if (globalThis.SharedArrayBuffer !== undefined &&
            o instanceof SharedArrayBuffer) {
            return 17;
        }
        if (o instanceof Promise) return 18;
        return 19;
      },
      _1604: o => [o],
      _1605: (o0, o1) => [o0, o1],
      _1606: (o0, o1, o2) => [o0, o1, o2],
      _1607: (o0, o1, o2, o3) => [o0, o1, o2, o3],
      _1608: (exn) => {
        if (exn instanceof Error) {
          return exn.stack;
        } else {
          return null;
        }
      },
      _1609: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI8ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      _1610: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI8ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      _1611: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI16ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      _1612: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI16ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      _1613: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI32ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      _1614: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI32ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      _1615: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmF32ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      _1616: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF32ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      _1617: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmF64ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      _1618: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF64ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      _1619: x0 => new ArrayBuffer(x0),
      _1620: s => {
        if (/[[\]{}()*+?.\\^$|]/.test(s)) {
            s = s.replace(/[[\]{}()*+?.\\^$|]/g, '\\$&');
        }
        return s;
      },
      _1622: x0 => x0.index,
      _1623: x0 => x0.groups,
      _1624: x0 => x0.flags,
      _1625: x0 => x0.multiline,
      _1626: x0 => x0.ignoreCase,
      _1627: x0 => x0.unicode,
      _1628: x0 => x0.dotAll,
      _1629: (x0,x1) => { x0.lastIndex = x1 },
      _1630: (o, p) => p in o,
      _1631: (o, p) => o[p],
      _1632: (o, p, v) => o[p] = v,
      _1634: (x0,x1,x2,x3) => ({name: x0,iv: x1,additionalData: x2,tagLength: x3}),
      _1653: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,iterations: x3}),
      _1656: () => new XMLHttpRequest(),
      _1657: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      _1659: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      _1660: (x0,x1) => x0.send(x1),
      _1661: x0 => x0.send(),
      _1663: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1663(f,arguments.length,x0) }),
      _1664: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1664(f,arguments.length,x0) }),
      _1669: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1669(f,arguments.length,x0) }),
      _1670: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1670(f,arguments.length,x0) }),
      _1671: (x0,x1) => x0.readAsText(x1),
      _1672: (module,f) => finalizeWrapper(f, function(x0) { return module.exports._1672(f,arguments.length,x0) }),
      _1674: x0 => globalThis.URL.createObjectURL(x0),
      _1676: x0 => ({type: x0}),
      _1677: (x0,x1) => new Blob(x0,x1),
      _1679: x0 => globalThis.URL.revokeObjectURL(x0),
      _1680: () => new AbortController(),
      _1681: x0 => x0.abort(),
      _1682: (x0,x1,x2,x3,x4,x5) => ({method: x0,headers: x1,body: x2,credentials: x3,redirect: x4,signal: x5}),
      _1683: (x0,x1) => globalThis.fetch(x0,x1),
      _1684: (x0,x1) => x0.get(x1),
      _1685: (module,f) => finalizeWrapper(f, function(x0,x1,x2) { return module.exports._1685(f,arguments.length,x0,x1,x2) }),
      _1686: (x0,x1) => x0.forEach(x1),
      _1687: x0 => x0.getReader(),
      _1688: x0 => x0.cancel(),
      _1689: x0 => x0.read(),
      _1699: () => globalThis.window.flutter_inappwebview,
      _1703: (x0,x1) => { x0.nativeCommunication = x1 },
      _1704: o => o instanceof Array,
      _1705: (a, i) => a.splice(i, 1)[0],
      _1708: a => a.pop(),
      _1709: (a, i) => a.splice(i, 1),
      _1710: (a, s) => a.join(s),
      _1711: (a, s, e) => a.slice(s, e),
      _1713: (a, b) => a == b ? 0 : (a > b ? 1 : -1),
      _1714: a => a.length,
      _1716: (a, i) => a[i],
      _1717: (a, i, v) => a[i] = v,
      _1719: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof ArrayBuffer) return 1;
        if (globalThis.SharedArrayBuffer !== undefined &&
            o instanceof SharedArrayBuffer) {
          return 2;
        }
        return 3;
      },
      _1720: (o, offsetInBytes, lengthInBytes) => {
        var dst = new ArrayBuffer(lengthInBytes);
        new Uint8Array(dst).set(new Uint8Array(o, offsetInBytes, lengthInBytes));
        return new DataView(dst);
      },
      _1722: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Uint8Array) return 1;
        return 2;
      },
      _1723: (o, start, length) => new Uint8Array(o.buffer, o.byteOffset + start, length),
      _1724: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Int8Array) return 1;
        return 2;
      },
      _1725: (o, start, length) => new Int8Array(o.buffer, o.byteOffset + start, length),
      _1726: o => o instanceof Uint8ClampedArray,
      _1727: (o, start, length) => new Uint8ClampedArray(o.buffer, o.byteOffset + start, length),
      _1728: o => o instanceof Uint16Array,
      _1729: (o, start, length) => new Uint16Array(o.buffer, o.byteOffset + start, length),
      _1730: o => o instanceof Int16Array,
      _1731: (o, start, length) => new Int16Array(o.buffer, o.byteOffset + start, length),
      _1732: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Uint32Array) return 1;
        return 2;
      },
      _1733: (o, start, length) => new Uint32Array(o.buffer, o.byteOffset + start, length),
      _1734: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Int32Array) return 1;
        return 2;
      },
      _1735: (o, start, length) => new Int32Array(o.buffer, o.byteOffset + start, length),
      _1737: (o, start, length) => new BigInt64Array(o.buffer, o.byteOffset + start, length),
      _1738: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Float32Array) return 1;
        return 2;
      },
      _1739: (o, start, length) => new Float32Array(o.buffer, o.byteOffset + start, length),
      _1740: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Float64Array) return 1;
        return 2;
      },
      _1741: (o, start, length) => new Float64Array(o.buffer, o.byteOffset + start, length),
      _1742: (a, i) => a.push(i),
      _1743: (t, s) => t.set(s),
      _1744: l => new DataView(new ArrayBuffer(l)),
      _1745: (o) => new DataView(o.buffer, o.byteOffset, o.byteLength),
      _1746: o => o.byteLength,
      _1747: o => o.buffer,
      _1748: o => o.byteOffset,
      _1749: Function.prototype.call.bind(Object.getOwnPropertyDescriptor(DataView.prototype, 'byteLength').get),
      _1750: (b, o) => new DataView(b, o),
      _1751: (b, o, l) => new DataView(b, o, l),
      _1752: Function.prototype.call.bind(DataView.prototype.getUint8),
      _1753: Function.prototype.call.bind(DataView.prototype.setUint8),
      _1754: Function.prototype.call.bind(DataView.prototype.getInt8),
      _1755: Function.prototype.call.bind(DataView.prototype.setInt8),
      _1756: Function.prototype.call.bind(DataView.prototype.getUint16),
      _1757: Function.prototype.call.bind(DataView.prototype.setUint16),
      _1758: Function.prototype.call.bind(DataView.prototype.getInt16),
      _1759: Function.prototype.call.bind(DataView.prototype.setInt16),
      _1760: Function.prototype.call.bind(DataView.prototype.getUint32),
      _1761: Function.prototype.call.bind(DataView.prototype.setUint32),
      _1762: Function.prototype.call.bind(DataView.prototype.getInt32),
      _1763: Function.prototype.call.bind(DataView.prototype.setInt32),
      _1764: Function.prototype.call.bind(DataView.prototype.getBigUint64),
      _1766: Function.prototype.call.bind(DataView.prototype.getBigInt64),
      _1767: Function.prototype.call.bind(DataView.prototype.setBigInt64),
      _1768: Function.prototype.call.bind(DataView.prototype.getFloat32),
      _1769: Function.prototype.call.bind(DataView.prototype.setFloat32),
      _1770: Function.prototype.call.bind(DataView.prototype.getFloat64),
      _1771: Function.prototype.call.bind(DataView.prototype.setFloat64),
      _1772: Function.prototype.call.bind(Number.prototype.toString),
      _1773: Function.prototype.call.bind(BigInt.prototype.toString),
      _1774: Function.prototype.call.bind(Number.prototype.toString),
      _1775: (d, digits) => d.toFixed(digits),
      _1778: (d, precision) => d.toPrecision(precision),
      _1788: () => globalThis.window.isSecureContext,
      _1789: () => globalThis.crypto.subtle,
      _1790: (x0,x1,x2) => globalThis.crypto.subtle.decrypt(x0,x1,x2),
      _1791: (x0,x1,x2) => globalThis.crypto.subtle.deriveBits(x0,x1,x2),
      _1794: (x0,x1,x2) => globalThis.crypto.subtle.encrypt(x0,x1,x2),
      _1797: (x0,x1,x2,x3,x4) => globalThis.crypto.subtle.importKey(x0,x1,x2,x3,x4),
      _1826: () => globalThis.document,
      _1828: () => globalThis.console,
      _1833: (x0,x1) => { x0.height = x1 },
      _1835: (x0,x1) => { x0.width = x1 },
      _1837: (x0,x1) => { x0.pointerEvents = x1 },
      _1846: x0 => x0.style,
      _1849: x0 => x0.src,
      _1850: (x0,x1) => { x0.src = x1 },
      _1851: x0 => x0.naturalWidth,
      _1852: x0 => x0.naturalHeight,
      _1867: (x0,x1) => x0.error(x1),
      _1872: x0 => x0.status,
      _1873: (x0,x1) => { x0.responseType = x1 },
      _1875: x0 => x0.response,
      _1924: x0 => x0.status,
      _1929: x0 => x0.responseText,
      _1988: (x0,x1) => { x0.draggable = x1 },
      _2004: x0 => x0.style,
      _2023: (x0,x1) => { x0.onchange = x1 },
      _2363: (x0,x1) => { x0.download = x1 },
      _2388: (x0,x1) => { x0.href = x1 },
      _2480: x0 => x0.src,
      _2481: (x0,x1) => { x0.src = x1 },
      _2484: x0 => x0.name,
      _2485: (x0,x1) => { x0.name = x1 },
      _2486: x0 => x0.sandbox,
      _2487: x0 => x0.allow,
      _2488: (x0,x1) => { x0.allow = x1 },
      _2489: x0 => x0.allowFullscreen,
      _2490: (x0,x1) => { x0.allowFullscreen = x1 },
      _2495: x0 => x0.referrerPolicy,
      _2496: (x0,x1) => { x0.referrerPolicy = x1 },
      _2576: x0 => x0.videoWidth,
      _2577: x0 => x0.videoHeight,
      _2581: (x0,x1) => { x0.playsInline = x1 },
      _2606: x0 => x0.error,
      _2607: x0 => x0.src,
      _2608: (x0,x1) => { x0.src = x1 },
      _2616: (x0,x1) => { x0.preload = x1 },
      _2617: x0 => x0.buffered,
      _2620: x0 => x0.currentTime,
      _2621: (x0,x1) => { x0.currentTime = x1 },
      _2622: x0 => x0.duration,
      _2627: (x0,x1) => { x0.playbackRate = x1 },
      _2634: (x0,x1) => { x0.autoplay = x1 },
      _2636: (x0,x1) => { x0.loop = x1 },
      _2638: (x0,x1) => { x0.controls = x1 },
      _2640: (x0,x1) => { x0.volume = x1 },
      _2642: (x0,x1) => { x0.muted = x1 },
      _2657: x0 => x0.code,
      _2658: x0 => x0.message,
      _2731: x0 => x0.length,
      _2927: (x0,x1) => { x0.accept = x1 },
      _2941: x0 => x0.files,
      _2967: (x0,x1) => { x0.multiple = x1 },
      _2985: (x0,x1) => { x0.type = x1 },
      _3704: () => globalThis.window,
      _3766: x0 => x0.navigator,
      _4021: x0 => x0.isSecureContext,
      _4024: x0 => x0.crypto,
      _4029: x0 => x0.sessionStorage,
      _4030: x0 => x0.localStorage,
      _4155: x0 => x0.userAgent,
      _4363: x0 => x0.length,
      _6308: x0 => x0.signal,
      _6369: x0 => x0.firstChild,
      _6380: () => globalThis.document,
      _6440: x0 => x0.documentElement,
      _6461: x0 => x0.body,
      _6503: x0 => x0.fullscreenElement,
      _6791: x0 => x0.id,
      _6792: (x0,x1) => { x0.id = x1 },
      _6819: x0 => x0.children,
      _7022: x0 => x0.length,
      _8137: x0 => x0.value,
      _8139: x0 => x0.done,
      _8319: x0 => x0.size,
      _8327: x0 => x0.name,
      _8333: x0 => x0.length,
      _8338: x0 => x0.result,
      _8345: (x0,x1) => { x0.onload = x1 },
      _8349: (x0,x1) => { x0.onerror = x1 },
      _8835: x0 => x0.url,
      _8837: x0 => x0.status,
      _8839: x0 => x0.statusText,
      _8840: x0 => x0.headers,
      _8841: x0 => x0.body,
      _10969: (x0,x1) => { x0.border = x1 },
      _11247: (x0,x1) => { x0.display = x1 },
      _11411: (x0,x1) => { x0.height = x1 },
      _12101: (x0,x1) => { x0.width = x1 },
      _12469: x0 => x0.name,
      _12470: x0 => x0.message,
      _12473: x0 => x0.subtle,

    };

    const baseImports = {
      dart2wasm: dart2wasm,
      Math: Math,
      Date: Date,
      Object: Object,
      Array: Array,
      Reflect: Reflect,
      WebAssembly: {
        JSTag: WebAssembly.JSTag,
      },
      s: [
        "([ \r\n\t]+)|([!-\\[\\]-‧‪-퟿豈-￿][̀-ͯ]*|[\ud800-\udbff][\udc00-\udfff][̀-ͯ]*|\\\\verb\\*([^]).*?\\3|\\\\verb([^*a-zA-Z]).*?\\4|\\\\operatorname\\*|\\\\[a-zA-Z@]+[ \r\n\t]*|\\\\[^\ud800-\udfff])",
      ],
      "": new Proxy({}, { get(_, prop) { return prop; } }),

    };

    const jsStringPolyfill = {
      "charCodeAt": (s, i) => s.charCodeAt(i),
      "compare": (s1, s2) => {
        if (s1 < s2) return -1;
        if (s1 > s2) return 1;
        return 0;
      },
      "concat": (s1, s2) => s1 + s2,
      "equals": (s1, s2) => s1 === s2,
      "fromCharCode": (i) => String.fromCharCode(i),
      "length": (s) => s.length,
      "substring": (s, a, b) => s.substring(a, b),
      "fromCharCodeArray": (a, start, end) => {
        if (end <= start) return '';

        const read = dartInstance.exports.$wasmI16ArrayGet;
        let result = '';
        let index = start;
        const chunkLength = Math.min(end - index, 500);
        let array = new Array(chunkLength);
        while (index < end) {
          const newChunkLength = Math.min(end - index, 500);
          for (let i = 0; i < newChunkLength; i++) {
            array[i] = read(a, index++);
          }
          if (newChunkLength < chunkLength) {
            array = array.slice(0, newChunkLength);
          }
          result += String.fromCharCode(...array);
        }
        return result;
      },
      "intoCharCodeArray": (s, a, start) => {
        if (s === '') return 0;

        const write = dartInstance.exports.$wasmI16ArraySet;
        for (var i = 0; i < s.length; ++i) {
          write(a, start++, s.charCodeAt(i));
        }
        return s.length;
      },
      "test": (s) => typeof s == "string",
    };


    

    dartInstance = await WebAssembly.instantiate(this.module, {
      ...baseImports,
      ...additionalImports,
      
      "wasm:js-string": jsStringPolyfill,
    });
    dartInstance.exports.$setThisModule(dartInstance);

    return new InstantiatedApp(this, dartInstance);
  }
}

class InstantiatedApp {
  constructor(compiledApp, instantiatedModule) {
    this.compiledApp = compiledApp;
    this.instantiatedModule = instantiatedModule;
  }

  // Call the main function with the given arguments.
  invokeMain(...args) {
    this.instantiatedModule.exports.$invokeMain(args);
  }
}
