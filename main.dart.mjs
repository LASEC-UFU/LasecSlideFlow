// Compiles a dart2wasm-generated main module from `source` which can then
// be instantiated via the `instantiate` method.
//
// `source` needs to be a `Response` object (or promise thereof) e.g. created
// via the `fetch()` JS API.
export async function compileStreaming(source) {
  const builtins = {builtins: ['js-string']};
  return new CompiledApp(
      await WebAssembly.compileStreaming(source, builtins), builtins);
}

// Compiles a dart2wasm-generated wasm module from `bytes` which is then
// instantiable via the `instantiate` method.
export async function compile(bytes) {
  const builtins = {builtins: ['js-string']};
  return new CompiledApp(await WebAssembly.compile(bytes, builtins), builtins);
}

class CompiledApp {
  constructor(module, builtins) {
    this.module = module;
    this.builtins = builtins;
  }

  // The second argument is an options object containing:
  // `loadDeferredModules` is a JS function that takes an array of module names
  //   matching wasm files produced by the dart2wasm compiler. It also takes a
  //   callback that should be invoked for each loaded module with 2 arguments:
  //   (1) the module name, (2) the loaded module in a format supported by
  //   `WebAssembly.compile` or `WebAssembly.compileStreaming`. The callback
  //   returns a Promise that resolves when the module is instantiated.
  //   loadDeferredModules should return a Promise that resolves when all the
  //   modules have been loaded and the callback promises have resolved.
  // `loadDeferredId` is a JS function that takes load ID produced by the
  //   compiler when the `use-load-ids` option is passed. Each load ID maps to
  //   one or more wasm files as specified in the emitted JSON file. It also
  //   takes a callback that should be invoked for each loaded module with 2
  //   arguments: (1) the module name, (2) the loaded module in a format
  //   supported by `WebAssembly.compile` or `WebAssembly.compileStreaming`.
  //   The callback returns a Promise that resolves when the module is
  //   instantiated.
  //   loadDeferredId should return a Promise that resolves when all the
  //   modules have been loaded and the callback promises have resolved.
  async instantiate(additionalImports, {loadDeferredModules, loadDeferredId} = {}) {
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
            AB: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      AC: Function.prototype.call.bind(DataView.prototype.setInt16),
      AD: x0 => x0.height,
      AE: (x0,x1) => x0.observe(x1),
      AF: x0 => x0.wheelDeltaY,
      AG: x0 => x0.next(),
      AH: x0 => x0.selectionDirection,
      AI: () => globalThis.WeakRef,
      AJ: o => o.byteLength,
      AK: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      AL: x0 => x0.format,
      AM: x0 => x0.repeat,
      AN: (x0,x1,x2,x3,x4,x5,x6,x7) => x0.unwrapKey(x1,x2,x3,x4,x5,x6,x7),
      AO: x0 => x0.done,
      B: s => printToConsole(s),
      BB: b => !!b,
      BC: Function.prototype.call.bind(DataView.prototype.setUint16),
      BD: x0 => x0.width,
      BE: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      BF: x0 => x0.wheelDeltaX,
      BG: x0 => x0.current(),
      BH: x0 => x0.selectionStart,
      BI: (a, i) => a.splice(i, 1),
      BJ: (d, precision) => d.toPrecision(precision),
      BK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      BL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      BM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      BN: (x0,x1,x2,x3,x4,x5) => x0.importKey(x1,x2,x3,x4,x5),
      BO: x0 => x0.read(),
      C: Function.prototype.call.bind(Number.prototype.toString),
      CB: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      CC: Function.prototype.call.bind(DataView.prototype.setUint8),
      CD: x0 => x0.screen,
      CE: x0 => new ResizeObserver(x0),
      CF: x0 => x0.key,
      CG: (x0,x1) => new Intl.v8BreakIterator(x0,x1),
      CH: x0 => x0.selectionEnd,
      CI: a => a.pop(),
      CJ: () => new AbortController(),
      CK: (x0,x1,x2) => x0.addEventListener(x1,x2),
      CL: (x0,x1) => { x0.onchange = x1 },
      CM: (x0,x1) => x0.removeAttribute(x1),
      CN: (x0,x1,x2,x3) => x0.generateKey(x1,x2,x3),
      CO: x0 => x0.body,
      D: Function.prototype.call.bind(String.prototype.indexOf),
      DB: (x0,x1) => x0.focus(x1),
      DC: Function.prototype.call.bind(DataView.prototype.setInt8),
      DD: o => {
        if (o === null || o === undefined) return 0;
        if (typeof(o) === 'string') return 1;
        return 2;
      },
      DE: (x0,x1) => x0.getPropertyValue(x1),
      DF: x0 => x0.identifier,
      DG: x0 => x0.v8BreakIterator,
      DH: x0 => x0.keyCode,
      DI: (map, o, v) => map.set(o, v),
      DJ: (x0,x1,x2,x3,x4,x5) => ({method: x0,headers: x1,body: x2,credentials: x3,redirect: x4,signal: x5}),
      DK: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      DL: (x0,x1) => x0.item(x1),
      DM: x0 => x0.load(),
      DN: (x0,x1,x2,x3,x4) => x0.wrapKey(x1,x2,x3,x4),
      DO: x0 => x0.assetBase,
      E: o => o,
      EB: () => ({}),
      EC: Function.prototype.call.bind(DataView.prototype.getInt8),
      ED: x0 => x0.tabIndex,
      EE: x0 => globalThis.parseFloat(x0),
      EF: x0 => x0.touches,
      EG: () => globalThis.Intl,
      EH: (x0,x1) => x0.scrollIntoView(x1),
      EI: (o, offsetInBytes, lengthInBytes) => {
        var dst = new ArrayBuffer(lengthInBytes);
        new Uint8Array(dst).set(new Uint8Array(o, offsetInBytes, lengthInBytes));
        return new DataView(dst);
      },
      EJ: (x0,x1) => globalThis.fetch(x0,x1),
      EK: x0 => x0.send(),
      EL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      EM: (x0,x1) => { x0.loop = x1 },
      EN: (x0,x1,x2) => x0.exportKey(x1,x2),
      EO: x0 => x0.loader,
      F: s => JSON.stringify(s),
      FB: (o, p, v) => o[p] = v,
      FC: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Int8Array) return 1;
        return 2;
      },
      FD: (x0,x1) => x0.contains(x1),
      FE: (x0,x1) => x0.getComputedStyle(x1),
      FF: x0 => x0.pressure,
      FG: (x0,x1) => x0.segment(x1),
      FH: x0 => x0.multiViewEnabled,
      FI: (a, s, e) => a.slice(s, e),
      FJ: (x0,x1) => x0.get(x1),
      FK: x0 => x0.status,
      FL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      FM: (x0,x1) => { x0.volume = x1 },
      FN: x0 => x0.crypto,
      FO: () => globalThis._flutter,
      G: o => {
        if (o === undefined || o === null) return 0;
        if (typeof o === 'number') return 1;
        return 2;
      },
      GB: () => [],
      GC: (o, start, length) => new Float64Array(o.buffer, o.byteOffset + start, length),
      GD: x0 => x0.activeElement,
      GE: x0 => x0.documentElement,
      GF: x0 => x0.tiltY,
      GG: x0 => x0.index,
      GH: (x0,x1) => x0.replaceWith(x1),
      GI: (o, p) => p in o,
      GJ: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      GK: x0 => x0.response,
      GL: (x0,x1) => x0.readAsText(x1),
      GM: (x0,x1) => { x0.muted = x1 },
      GN: x0 => x0.isSecureContext,
      H: x0 => x0.index,
      HB: (a, i) => a.push(i),
      HC: (o, start, length) => new Float32Array(o.buffer, o.byteOffset + start, length),
      HD: x0 => x0.parentNode,
      HE: x0 => x0.computedStyleMap(),
      HF: x0 => x0.tiltX,
      HG: x0 => x0.next(),
      HH: (x0,x1) => { x0.type = x1 },
      HI: x0 => x0.groups,
      HJ: (x0,x1) => x0.forEach(x1),
      HK: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      HL: (x0,x1) => { x0.onerror = x1 },
      HM: (x0,x1) => { x0.src = x1 },
      HN: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1,x2) { return wasmFunction(f,arguments.length,x0,x1,x2) }),
      I: (exn) => {
        let stackString = exn.toString();
        let frames = stackString.split('\n');
        let drop = 4;
        if (frames[0].startsWith('Error')) {
            drop += 1;
        }
        return frames.slice(drop).join('\n');
      },
      IB: x0 => new Int8Array(x0),
      IC: (o, start, length) => new Uint32Array(o.buffer, o.byteOffset + start, length),
      ID: x0 => x0.tagName,
      IE: (x0,x1) => x0.get(x1),
      IF: x0 => x0.pointerType,
      IG: x0 => x0.value,
      IH: (x0,x1) => { x0.className = x1 },
      II: x0 => x0.naturalHeight,
      IJ: x0 => x0.name,
      IK: (x0,x1) => { x0.responseType = x1 },
      IL: (x0,x1) => { x0.onload = x1 },
      IM: x0 => x0.message,
      IN: (x0,x1) => { x0.nativeCommunication = x1 },
      J: () => new Error().stack,
      JB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI8ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      JC: (o, start, length) => new Int32Array(o.buffer, o.byteOffset + start, length),
      JD: x0 => x0.target,
      JE: (o, p) => p in o,
      JF: x0 => x0.pointerId,
      JG: x0 => x0.done,
      JH: (x0,x1) => { x0.tabIndex = x1 },
      JI: x0 => x0.naturalWidth,
      JJ: x0 => x0.statusText,
      JK: () => new XMLHttpRequest(),
      JL: x0 => x0.name,
      JM: x0 => x0.code,
      JN: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      K: o => String(o),
      KB: x0 => new Uint8Array(x0),
      KC: (o, start, length) => new Uint16Array(o.buffer, o.byteOffset + start, length),
      KD: x0 => x0.clientY,
      KE: (x0,x1) => { x0.textContent = x1 },
      KF: x0 => x0.getCoalescedEvents(),
      KG: (o, m, a) => o[m].apply(o, a),
      KH: (x0,x1) => { x0.name = x1 },
      KI: (x0,x1) => x0.createElement(x1),
      KJ: x0 => x0.url,
      KK: x0 => x0.clearMarks(),
      KL: x0 => x0.length,
      KM: x0 => x0.error,
      KN: (o, p, v) => o[p] = v,
      L: o => o === undefined,
      LB: x0 => new Uint8ClampedArray(x0),
      LC: (o, start, length) => new Int16Array(o.buffer, o.byteOffset + start, length),
      LD: x0 => x0.clientX,
      LE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      LF: (x0,x1) => x0.getModifierState(x1),
      LG: x0 => x0.iterator,
      LH: (x0,x1) => { x0.placeholder = x1 },
      LI: (x0,x1) => { x0.pointerEvents = x1 },
      LJ: x0 => x0.status,
      LK: x0 => x0.clearMeasures(),
      LL: x0 => x0.files,
      LM: (x0,x1) => x0.start(x1),
      LN: (o,s,v) => o[s] = v,
      M: (x0,x1) => x0.exec(x1),
      MB: x0 => new Int16Array(x0),
      MC: (o, start, length) => new Uint8ClampedArray(o.buffer, o.byteOffset + start, length),
      MD: (x0,x1,x2) => x0.setAttribute(x1,x2),
      ME: x0 => x0.matches,
      MF: s => s.trimLeft(),
      MG: () => globalThis.Symbol,
      MH: (x0,x1) => { x0.autocomplete = x1 },
      MI: (x0,x1) => { x0.height = x1 },
      MJ: x0 => x0.getReader(),
      MK: (x0,x1) => x0.parse(x1),
      ML: (x0,x1) => { x0.accept = x1 },
      MM: (x0,x1) => x0.end(x1),
      MN: () => Symbol("jsBoxedDartObjectProperty"),
      N: (x0,x1) => { x0.lastIndex = x1 },
      NB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI16ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      NC: (o, start, length) => new Uint8Array(o.buffer, o.byteOffset + start, length),
      ND: x0 => x0.getBoundingClientRect(),
      NE: (x0,x1) => x0.matchMedia(x1),
      NF: s => s.toUpperCase(),
      NG: (x0,x1) => new Intl.Segmenter(x0,x1),
      NH: (x0,x1) => { x0.name = x1 },
      NI: (x0,x1) => { x0.width = x1 },
      NJ: x0 => x0.read(),
      NK: (x0,x1,x2) => x0.mark(x1,x2),
      NL: (x0,x1) => { x0.type = x1 },
      NM: x0 => x0.length,
      NN: () => globalThis.window.flutter_inappwebview,
      O: o => o,
      OB: x0 => new Uint16Array(x0),
      OC: (o, start, length) => new Int8Array(o.buffer, o.byteOffset + start, length),
      OD: (ms, c) =>
      setTimeout(() => dartInstance.exports.$invokeCallback(c),ms),
      OE: x0 => x0.matches,
      OF: x0 => x0.pop(),
      OG: x0 => x0.Segmenter,
      OH: (x0,x1) => { x0.placeholder = x1 },
      OI: x0 => x0.style,
      OJ: x0 => x0.value,
      OK: (x0,x1,x2,x3) => x0.measure(x1,x2,x3),
      OL: (x0,x1,x2,x3) => ({name: x0,iv: x1,additionalData: x2,tagLength: x3}),
      OM: x0 => x0.buffered,
      ON: (x0,x1) => x0.getResponseHeader(x1),
      P: (s, m) => {
        try {
          return new RegExp(s, m);
        } catch (e) {
          return String(e);
        }
      },
      PB: x0 => new Int32Array(x0),
      PC: (x0,x1) => x0.querySelector(x1),
      PD: s => new Date(s * 1000).getTimezoneOffset() * 60,
      PE: o => typeof o === 'function' && o[jsWrappedDartFunctionSymbol] === true,
      PF: x0 => x0.flags,
      PG: x0 => x0.buffer,
      PH: (x0,x1) => { x0.action = x1 },
      PI: (x0,x1) => { x0.src = x1 },
      PJ: x0 => x0.done,
      PK: (o) => {
        const typeofValue = typeof o;
        return (typeofValue === 'object') ||
            typeofValue === 'function';
      },
      PL: (x0,x1,x2) => globalThis.crypto.subtle.encrypt(x0,x1,x2),
      PM: x0 => x0.videoWidth,
      PN: x0 => x0.responseText,
      Q: o => o instanceof RegExp,
      QB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmI32ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      QC: (x0,x1) => x0.item(x1),
      QD: Date.now,
      QE: f => f.dartFunction,
      QF: (a, s) => a.join(s),
      QG: x0 => x0.wasmMemory,
      QH: (x0,x1) => { x0.method = x1 },
      QI: () => globalThis.document,
      QJ: x0 => x0.cancel(),
      QK: () => globalThis.JSON,
      QL: (x0,x1,x2,x3,x4) => globalThis.crypto.subtle.importKey(x0,x1,x2,x3,x4),
      QM: x0 => x0.videoHeight,
      QN: (x0,x1) => x0.send(x1),
      R: (string, times) => string.repeat(times),
      RB: x0 => new Uint32Array(x0),
      RC: x0 => x0.length,
      RD: (handle) => clearTimeout(handle),
      RE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      RF: (x0,x1) => x0.error(x1),
      RG: () => globalThis.window._flutter_skwasmInstance,
      RH: (x0,x1) => { x0.noValidate = x1 },
      RI: x0 => x0.src,
      RJ: x0 => x0.body,
      RK: x0 => x0.clearMarks,
      RL: () => globalThis.window.isSecureContext,
      RM: x0 => x0.duration,
      RN: x0 => x0.status,
      S: (s, p, i) => s.lastIndexOf(p, i),
      SB: x0 => new Float32Array(x0),
      SC: (x0,x1) => x0.querySelectorAll(x1),
      SD: (x0,x1) => x0.closest(x1),
      SE: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      SF: () => globalThis.console,
      SG: () => new TextDecoder(),
      SH: (x0,x1) => x0.removeAttribute(x1),
      SI: (x0,x1) => x0.revokeObjectURL(x1),
      SJ: x0 => x0.headers,
      SK: x0 => x0.clearMeasures,
      SL: () => globalThis.crypto.subtle,
      SM: (x0,x1) => { x0.playsInline = x1 },
      SN: (x0,x1,x2) => x0.setRequestHeader(x1,x2),
      T: o => o,
      TB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmF32ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      TC: (x0,x1) => x0.getAttribute(x1),
      TD: x0 => x0.bottom,
      TE: (p, s, f) => p.then(s, (e) => f(e, e === undefined)),
      TF: s => s.trimRight(),
      TG: (x0,x1,x2,x3) => x0.pushState(x1,x2,x3),
      TH: x0 => x0.isConnected,
      TI: (x0,x1) => { x0.src = x1 },
      TJ: x0 => x0.signal,
      TK: x0 => x0.mark,
      TL: (x0,x1,x2) => globalThis.crypto.subtle.decrypt(x0,x1,x2),
      TM: (x0,x1) => { x0.controls = x1 },
      TN: (x0,x1,x2) => x0.setAttribute(x1,x2),
      U: o => {
        if (o === undefined || o === null) return 0;
        if (typeof o === 'boolean') return 1;
        return 2;
      },
      UB: x0 => new Float64Array(x0),
      UC: x0 => x0.remove(),
      UD: x0 => x0.top,
      UE: (o, i) => o[i],
      UF: x0 => x0.blur(),
      UG: x0 => x0.history,
      UH: x0 => x0.click(),
      UI: (x0,x1,x2,x3,x4) => globalThis.createImageBitmap(x0,x1,x2,x3,x4),
      UJ: x0 => ({type: x0}),
      UK: x0 => x0.measure,
      UL: (x0,x1,x2,x3) => ({name: x0,hash: x1,salt: x2,iterations: x3}),
      UM: (x0,x1) => { x0.autoplay = x1 },
      UN: (x0,x1) => { x0.csp = x1 },
      V: x0 => x0.dotAll,
      VB: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const getValue = dartInstance.exports.$wasmF64ArrayGet;
        for (let i = 0; i < length; i++) {
          jsArray[jsArrayOffset + i] = getValue(wasmArray, wasmArrayOffset + i);
        }
      },
      VC: (x0,x1) => x0.appendChild(x1),
      VD: x0 => x0.right,
      VE: o => o.length,
      VF: x0 => x0.button,
      VG: x0 => x0.search,
      VH: (x0,x1) => x0.getElementsByClassName(x1),
      VI: x0 => x0.naturalHeight,
      VJ: (x0,x1) => new Blob(x0,x1),
      VK: () => globalThis.performance,
      VL: (x0,x1,x2) => globalThis.crypto.subtle.deriveBits(x0,x1,x2),
      VM: (x0,x1) => { x0.id = x1 },
      VN: x0 => x0.csp,
      W: x0 => x0.unicode,
      WB: x0 => new ArrayBuffer(x0),
      WC: (x0,x1) => x0.append(x1),
      WD: x0 => x0.left,
      WE: o => {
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
      WF: x0 => x0.innerHeight,
      WG: x0 => x0.location,
      WH: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF32ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      WI: x0 => x0.naturalWidth,
      WJ: x0 => globalThis.URL.createObjectURL(x0),
      WK: (a, i) => a.splice(i, 1)[0],
      WL: x0 => x0.exitFullscreen(),
      WM: x0 => x0.currentTime,
      WN: (x0,x1) => { x0.name = x1 },
      X: x0 => x0.ignoreCase,
      XB: (x0,x1,x2) => new Uint8Array(x0,x1,x2),
      XC: (x0,x1,x2,x3) => x0.setProperty(x1,x2,x3),
      XD: x0 => x0.clientY,
      XE: x0 => x0.language,
      XF: x0 => x0.innerWidth,
      XG: x0 => x0.pathname,
      XH: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmF64ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      XI: x0 => x0.decode(),
      XJ: (x0,x1) => x0.append(x1),
      XK: x0 => x0.abort(),
      XL: x0 => x0.requestFullscreen(),
      XM: x0 => x0.pause(),
      XN: x0 => x0.name,
      Y: x0 => x0.multiline,
      YB: (x0,x1,x2) => new DataView(x0,x1,x2),
      YC: x0 => x0.style,
      YD: x0 => x0.clientX,
      YE: (x0,x1,x2,x3) => x0.register(x1,x2,x3),
      YF: x0 => x0.height,
      YG: (x0,x1,x2,x3) => x0.replaceState(x1,x2,x3),
      YH: (x0,x1) => x0.dispatchEvent(x1),
      YI: (x0,x1) => { x0.decoding = x1 },
      YJ: x0 => x0.click(),
      YK: (x0,x1) => { x0.width = x1 },
      YL: x0 => x0.documentElement,
      YM: x0 => x0.play(),
      YN: (x0,x1) => { x0.referrerPolicy = x1 },
      Z: Function.prototype.call.bind(Number.prototype.toString),
      ZB: (o, p) => o[p],
      ZC: x0 => x0.debugShowSemanticsNodes,
      ZD: x0 => x0.changedTouches,
      ZE: () => globalThis.window.FinalizationRegistry,
      ZF: x0 => x0.width,
      ZG: o => {
        const proto = Object.getPrototypeOf(o);
        return proto === Object.prototype || proto === null;
      },
      ZH: (x0,x1) => x0.createEvent(x1),
      ZI: (x0,x1) => { x0.crossOrigin = x1 },
      ZJ: x0 => x0.remove(),
      ZK: (x0,x1) => { x0.height = x1 },
      ZL: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      ZM: x0 => x0.message,
      ZN: x0 => x0.referrerPolicy,
      a: Function.prototype.call.bind(BigInt.prototype.toString),
      aB: (o) => new DataView(o.buffer, o.byteOffset, o.byteLength),
      aC: (x0,x1) => x0.warn(x1),
      aD: x0 => x0.offsetY,
      aE: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      aF: x0 => x0.clientHeight,
      aG: o => Object.keys(o),
      aH: (x0,x1,x2,x3) => x0.initEvent(x1,x2,x3),
      aI: (x0,x1) => x0.createObjectURL(x1),
      aJ: x0 => globalThis.URL.revokeObjectURL(x0),
      aK: (x0,x1) => { x0.allowFullscreen = x1 },
      aL: (x0,x1,x2) => x0.addEventListener(x1,x2),
      aM: (x0,x1) => { x0.currentTime = x1 },
      aN: x0 => x0.allowFullscreen,
      b: (exn) => {
        if (exn instanceof Error) {
          return exn.stack;
        } else {
          return null;
        }
      },
      bB: Function.prototype.call.bind(Object.getOwnPropertyDescriptor(DataView.prototype, 'byteLength').get),
      bC: x0 => x0.console,
      bD: x0 => x0.offsetX,
      bE: x0 => new window.FinalizationRegistry(x0),
      bF: x0 => x0.clientWidth,
      bG: x0 => x0.state,
      bH: x0 => x0.readText(),
      bI: x0 => x0.URL,
      bJ: x0 => x0.body,
      bK: (x0,x1) => { x0.allow = x1 },
      bL: x0 => x0.fullscreenElement,
      bM: (x0,x1) => { x0.playbackRate = x1 },
      bN: x0 => x0.allow,
      c: (c) =>
      queueMicrotask(() => dartInstance.exports.$invokeCallback(c)),
      cB: o => o.byteOffset,
      cC: () => globalThis.window,
      cD: x0 => x0.type,
      cE: (x0,x1) => x0.unregister(x1),
      cF: (x0,x1) => { x0.content = x1 },
      cG: x0 => x0.hash,
      cH: x0 => x0.clipboard,
      cI: x0 => new Blob(x0),
      cJ: () => globalThis.document,
      cK: (x0,x1) => { x0.border = x1 },
      cL: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      cM: x0 => x0.userAgent,
      cN: (x0,x1) => { x0.display = x1 },
      d: (x0,x1) => x0.didCreateEngineInitializer(x1),
      dB: o => o.buffer,
      dC: (o, c) => o instanceof c,
      dD: x0 => x0.maxTouchPoints,
      dE: (x0,x1) => x0.contains(x1),
      dF: (x0,x1) => { x0.name = x1 },
      dG: x0 => x0.state,
      dH: (x0,x1) => x0.writeText(x1),
      dI: (x0,x1,x2,x3,x4) => ({type: x0,data: x1,premultiplyAlpha: x2,colorSpaceConversion: x3,preferAnimation: x4}),
      dJ: (x0,x1) => { x0.download = x1 },
      dK: x0 => x0.style,
      dL: (x0,x1,x2) => x0.insertBefore(x1,x2),
      dM: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      dN: x0 => x0.src,
      e: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      eB: Function.prototype.call.bind(DataView.prototype.getUint8),
      eC: (x0,x1) => x0[x1],
      eD: x0 => x0.platform,
      eE: (s) => +s,
      eF: x0 => x0.head,
      eG: (x0,x1) => x0.go(x1),
      eH: x0 => x0.unlock(),
      eI: x0 => new window.ImageDecoder(x0),
      eJ: (x0,x1) => { x0.href = x1 },
      eK: (x0,x1) => { x0.src = x1 },
      eL: x0 => x0.id,
      eM: (x0,x1) => x0.removeItem(x1),
      eN: (x0,x1) => x0.item(x1),
      f: (wasmFunction,f) => finalizeWrapper(f, function() { return wasmFunction(f,arguments.length) }),
      fB: (b, o) => new DataView(b, o),
      fC: x0 => x0.length,
      fD: x0 => x0.body,
      fE: s => {
        if (!/^\s*[+-]?(?:Infinity|NaN|(?:\.\d+|\d+(?:\.\d*)?)(?:[eE][+-]?\d+)?)\s*$/.test(s)) {
          return NaN;
        }
        return parseFloat(s);
      },
      fF: (x0,x1) => x0.removeChild(x1),
      fG: x0 => x0.parentElement,
      fH: (x0,x1) => x0.lock(x1),
      fI: x0 => x0.name,
      fJ: (x0,x1) => x0.createElement(x1),
      fK: (x0,x1,x2,x3) => x0.putImageData(x1,x2,x3),
      fL: x0 => x0.offsetHeight,
      fM: x0 => x0.localStorage,
      fN: x0 => x0.length,
      g: (x0,x1) => ({initializeEngine: x0,autoStart: x1}),
      gB: (b, o, l) => new DataView(b, o, l),
      gC: (string, token) => string.split(token),
      gD: () => globalThis.document,
      gE: s => s.trim(),
      gF: x0 => x0.firstChild,
      gG: (x0,x1) => x0.querySelectorAll(x1),
      gH: x0 => x0.orientation,
      gI: x0 => x0.repetitionCount,
      gJ: () => new FileReader(),
      gK: x0 => x0.arrayBuffer(),
      gL: x0 => x0.offsetWidth,
      gM: (x0,x1) => x0.getItem(x1),
      gN: x0 => x0.sandbox,
      h: (wasmFunction,f) => finalizeWrapper(f, function(x0,x1) { return wasmFunction(f,arguments.length,x0,x1) }),
      hB: Function.prototype.call.bind(DataView.prototype.getFloat64),
      hC: o => o instanceof Array,
      hD: (x0,x1,x2) => x0.addEventListener(x1,x2),
      hE: x0 => x0.classList,
      hF: x0 => x0.viewConstraints,
      hG: (d, digits) => d.toFixed(digits),
      hH: (x0,x1) => x0.querySelector(x1),
      hI: x0 => x0.frameCount,
      hJ: (x0,x1) => x0.readAsArrayBuffer(x1),
      hK: (x0,x1) => x0.transferFromImageBitmap(x1),
      hL: x0 => x0.stopPropagation(),
      hM: (x0,x1) => x0.key(x1),
      hN: x0 => x0.id,
      i: x0 => new Promise(x0),
      iB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Float64Array) return 1;
        return 2;
      },
      iC: (a, i) => a[i],
      iD: x0 => x0.hasFocus(),
      iE: x0 => x0.preventDefault(),
      iF: x0 => x0.hostElement,
      iG: x0 => x0.maxHeight,
      iH: (x0,x1) => { x0.title = x1 },
      iI: x0 => x0.selectedTrack,
      iJ: x0 => x0.result,
      iK: x0 => x0.height,
      iL: x0 => x0.disabled,
      iM: x0 => x0.length,
      iN: (x0,x1) => x0.getCookieExpirationDate(x1),
      j: (x0,x1,x2) => x0.call(x1,x2),
      jB: Function.prototype.call.bind(DataView.prototype.setFloat64),
      jC: a => a.length,
      jD: x0 => x0.relatedTarget,
      jE: x0 => x0.parent,
      jF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      jG: x0 => x0.maxWidth,
      jH: (x0,x1) => x0.vibrate(x1),
      jI: x0 => x0.completed,
      jJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      jK: x0 => x0.width,
      jL: (x0,x1) => { x0.min = x1 },
      jM: (x0,x1,x2) => x0.setItem(x1,x2),
      jN: (x0,x1) => x0.querySelector(x1),
      k: (constructor, args) => {
        const factoryFunction = constructor.bind.apply(
            constructor, [null, ...args]);
        return new factoryFunction();
      },
      kB: (t, s) => t.set(s),
      kC: (x0,x1) => x0.test(x1),
      kD: x0 => x0.shiftKey,
      kE: x0 => x0.timeStamp,
      kF: x0 => ({runApp: x0}),
      kG: x0 => x0.minHeight,
      kH: x0 => x0.arrayBuffer(),
      kI: x0 => x0.ready,
      kJ: (x0,x1,x2,x3) => x0.addEventListener(x1,x2,x3),
      kK: x0 => x0.rasterEndMilliseconds,
      kL: (x0,x1) => { x0.max = x1 },
      kM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      kN: (x0,x1) => x0.appendChild(x1),
      l: x0 => new Array(x0),
      lB: Function.prototype.call.bind(DataView.prototype.setFloat32),
      lC: x0 => x0.userAgent,
      lD: (decoder, codeUnits) => decoder.decode(codeUnits),
      lE: (x0,x1) => x0.hasAttribute(x1),
      lF: Function.prototype.call.bind(DataView.prototype.getBigInt64),
      lG: x0 => x0.minWidth,
      lH: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof ArrayBuffer) return 1;
        if (globalThis.SharedArrayBuffer !== undefined &&
            o instanceof SharedArrayBuffer) {
          return 2;
        }
        return 3;
      },
      lI: x0 => x0.tracks,
      lJ: (x0,x1,x2,x3) => x0.removeEventListener(x1,x2,x3),
      lK: x0 => x0.rasterStartMilliseconds,
      lL: (x0,x1) => { x0.disabled = x1 },
      lM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      lN: (x0,x1) => x0.removeChild(x1),
      m: o => [o],
      mB: Function.prototype.call.bind(DataView.prototype.getFloat32),
      mC: x0 => x0.navigator,
      mD: () => new TextDecoder("utf-8", {fatal: true}),
      mE: x0 => x0.buttons,
      mF: Function.prototype.call.bind(DataView.prototype.setBigInt64),
      mG: (x0,x1) => x0.removeProperty(x1),
      mH: x0 => x0.status,
      mI: x0 => x0.close(),
      mJ: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      mK: x0 => x0.imageBitmaps,
      mL: (x0,x1) => { x0.scrollLeft = x1 },
      mM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      mN: x0 => x0.firstChild,
      n: (o0, o1) => [o0, o1],
      nB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Float32Array) return 1;
        return 2;
      },
      nC: Function.prototype.call.bind(String.prototype.toLowerCase),
      nD: () => new TextDecoder("utf-8", {fatal: false}),
      nE: x0 => x0.ctrlKey,
      nF: (o, start, length) => new BigInt64Array(o.buffer, o.byteOffset + start, length),
      nG: (x0,x1) => x0.add(x1),
      nH: (x0,x1) => x0.fetch(x1),
      nI: (x0,x1) => ({frameIndex: x0,completeFramesOnly: x1}),
      nJ: () => new XMLHttpRequest(),
      nK: (x0,x1) => { x0.height = x1 },
      nL: (x0,x1) => { x0.spellcheck = x1 },
      nM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      nN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      o: (o0, o1, o2) => [o0, o1, o2],
      oB: Function.prototype.call.bind(DataView.prototype.getUint32),
      oC: Object.is,
      oD: (a, i, v) => a[i] = v,
      oE: x0 => x0.y,
      oF: () => typeof dartUseDateNowForTicks !== "undefined",
      oG: x0 => x0.data,
      oH: x0 => x0.content,
      oI: (x0,x1) => x0.decode(x1),
      oJ: (x0,x1,x2,x3) => x0.open(x1,x2,x3),
      oK: (x0,x1) => { x0.width = x1 },
      oL: (x0,x1) => { x0.disabled = x1 },
      oM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      oN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      p: (o0, o1, o2, o3) => [o0, o1, o2, o3],
      pB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Uint32Array) return 1;
        return 2;
      },
      pC: x0 => x0.vendor,
      pD: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI8ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      pE: x0 => x0.x,
      pF: () => Date.now(),
      pG: (x0,x1) => { x0.scrollTop = x1 },
      pH: x0 => x0.document,
      pI: x0 => x0.displayHeight,
      pJ: x0 => x0.send(),
      pK: x0 => x0.convertToBlob(),
      pL: x0 => x0.canvasKitMaximumSurfaces,
      pM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      pN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      q: (x0,x1,x2) => { x0[x1] = x2 },
      qB: Function.prototype.call.bind(DataView.prototype.getInt32),
      qC: (x0,x1) => x0.createTextNode(x1),
      qD: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI16ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      qE: x0 => x0.scrollTop,
      qF: () => 1000 * performance.now(),
      qG: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      qH: (handle) => clearInterval(handle),
      qI: x0 => x0.displayWidth,
      qJ: x0 => x0.type,
      qK: (x0,x1,x2) => new ImageData(x0,x1,x2),
      qL: x0 => x0.nextSibling,
      qM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      qN: x0 => x0.size,
      r: (o, p) => o[p],
      rB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Int32Array) return 1;
        return 2;
      },
      rC: (x0,x1) => { x0.id = x1 },
      rD: (jsArray, jsArrayOffset, wasmArray, wasmArrayOffset, length) => {
        const setValue = dartInstance.exports.$wasmI32ArraySet;
        for (let i = 0; i < length; i++) {
          setValue(wasmArray, wasmArrayOffset + i, jsArray[jsArrayOffset + i]);
        }
      },
      rE: x0 => x0.offsetTop,
      rF: (x0,x1) => x0.requestAnimationFrame(x1),
      rG: (x0,x1) => { x0.value = x1 },
      rH: (ms, c) =>
      setInterval(() => dartInstance.exports.$invokeCallback(c), ms),
      rI: x0 => x0.duration,
      rJ: x0 => x0.response,
      rK: (x0,x1) => x0.getContext(x1),
      rL: (x0,x1) => x0.debug(x1),
      rM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      rN: x0 => x0.parentNode,
      s: () => globalThis,
      sB: o => o instanceof Uint16Array,
      sC: (x0,x1) => { x0.nonce = x1 },
      sD: x0 => x0.visibilityState,
      sE: x0 => x0.scrollLeft,
      sF: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      sG: (x0,x1,x2) => x0.setSelectionRange(x1,x2),
      sH: () => Date.now(),
      sI: x0 => x0.image,
      sJ: (x0,x1) => { x0.responseType = x1 },
      sK: (x0,x1) => new OffscreenCanvas(x0,x1),
      sL: x0 => x0.hostElement,
      sM: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      sN: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      t: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      tB: Function.prototype.call.bind(DataView.prototype.getUint16),
      tC: x0 => x0.nonce,
      tD: (x0,x1,x2) => x0.removeEventListener(x1,x2),
      tE: x0 => x0.offsetLeft,
      tF: x0 => x0.now(),
      tG: (x0,x1) => { x0.value = x1 },
      tH: x0 => x0.debugSkipFontRetryDelay,
      tI: () => globalThis.window.ImageDecoder,
      tJ: x0 => x0.vendor,
      tK: x0 => x0.allocationSize(),
      tL: x0 => x0.location,
      tM: (x0,x1) => { x0.preload = x1 },
      tN: x0 => x0.target,
      u: (wasmFunction,f) => finalizeWrapper(f, function(x0) { return wasmFunction(f,arguments.length,x0) }),
      uB: o => o instanceof Int16Array,
      uC: () => globalThis.window.flutterConfiguration,
      uD: x0 => x0.disconnect(),
      uE: x0 => x0.offsetParent,
      uF: x0 => x0.performance,
      uG: s => {
        if (/[[\]{}()*+?.\\^$|]/.test(s)) {
            s = s.replace(/[[\]{}()*+?.\\^$|]/g, '\\$&');
        }
        return s;
      },
      uH: (x0,x1,x2) => x0.set(x1,x2),
      uI: Function.prototype.call.bind(DataView.prototype.getBigUint64),
      uJ: x0 => x0.navigator,
      uK: (x0,x1) => x0.copyTo(x1),
      uL: (x0,x1) => x0.getModifierState(x1),
      uM: x0 => x0.src,
      uN: (x0,x1) => { x0.multiple = x1 },
      v: (x0,x1) => ({addView: x0,removeView: x1}),
      vB: Function.prototype.call.bind(DataView.prototype.getInt16),
      vC: (x0,x1) => x0.attachShadow(x1),
      vD: x0 => new Intl.Locale(x0),
      vE: (o, p, r) => o.replace(p, () => r),
      vF: x0 => new Uint8Array(x0),
      vG: x0 => x0.value,
      vH: x0 => x0.fontFallbackBaseUrl,
      vI: (x0,x1) => x0.getRandomValues(x1),
      vJ: () => globalThis.window,
      vK: (x0,x1) => { x0.height = x1 },
      vL: x0 => x0.metaKey,
      vM: (x0,x1) => x0.setSinkId(x1),
      vN: (x0,x1) => { x0.draggable = x1 },
      w: (l, r) => l === r,
      wB: o => o instanceof Uint8ClampedArray,
      wC: (x0,x1) => x0.createElement(x1),
      wD: x0 => x0.region,
      wE: (o, p, r) => o.replaceAll(p, () => r),
      wF: (x0,x1,x2) => x0.slice(x1,x2),
      wG: x0 => x0.selectionDirection,
      wH: (map, o) => map.get(o),
      wI: () => globalThis.crypto,
      wJ: x0 => new Blob(x0),
      wK: (x0,x1) => { x0.width = x1 },
      wL: x0 => x0.altKey,
      wM: (x0,x1) => x0.getRandomValues(x1),
      wN: (x0,x1) => { x0.target = x1 },
      x: x0 => x0.random(),
      xB: o => {
        if (o === null || o === undefined) return 0;
        if (o instanceof Uint8Array) return 1;
        return 2;
      },
      xC: x0 => x0.scale,
      xD: x0 => x0.script,
      xE: x0 => x0.deltaMode,
      xF: (x0,x1) => x0.decode(x1),
      xG: x0 => x0.selectionStart,
      xH: () => new WeakMap(),
      xI: l => new DataView(new ArrayBuffer(l)),
      xJ: x0 => globalThis.fetch(x0),
      xK: (x0,x1) => x0.toDataURL(x1),
      xL: x0 => x0.ctrlKey,
      xM: (x0,x1,x2,x3) => x0.encrypt(x1,x2,x3),
      xN: x0 => x0.length,
      y: () => globalThis.Math,
      yB: Function.prototype.call.bind(DataView.prototype.setInt32),
      yC: x0 => x0.visualViewport,
      yD: x0 => x0.language,
      yE: x0 => x0.deltaY,
      yF: (x0,x1) => x0.adoptText(x1),
      yG: x0 => x0.selectionEnd,
      yH: x0 => new WeakRef(x0),
      yI: () => {
        return typeof process != "undefined" &&
               Object.prototype.toString.call(process) == "[object process]" &&
               process.platform == "win32"
      },
      yJ: x0 => x0.arrayBuffer(),
      yK: (x0,x1,x2,x3) => x0.drawImage(x1,x2,x3),
      yL: x0 => x0.isComposing,
      yM: x0 => x0.sessionStorage,
      yN: x0 => x0.getReader(),
      z: (x0,x1) => x0.prepend(x1),
      zB: Function.prototype.call.bind(DataView.prototype.setUint32),
      zC: x0 => x0.devicePixelRatio,
      zD: x0 => x0.languages,
      zE: x0 => x0.deltaX,
      zF: x0 => x0.first(),
      zG: x0 => x0.value,
      zH: x0 => x0.deref(),
      zI: () => {
        // On browsers return `globalThis.location.href`
        if (globalThis.location != null) {
          return globalThis.location.href;
        }
        return null;
      },
      zJ: x0 => x0.decode(),
      zK: (x0,x1) => x0.getContext(x1),
      zL: x0 => x0.code,
      zM: x0 => x0.subtle,
      zN: x0 => x0.value,

    };

    const baseImports = {
      _: dart2wasm,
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
