// Loads the safe paste engine (WebAssembly) in a page, a worker, a service worker or Node.
//
//   const engine = await createEngine(fetch("safe-paste-engine.wasm"));   // or bytes, or a module
//   engine.call({ op: "protect", text });   // the JSON protocol of docs/safe-paste.md
//   await engine.ready;                      // after a crash: true once it runs again
//
// The module gets a clock, random numbers and nothing else: no files, no network, no output.
// A crash of the module fails closed: that call answers `{ok: false, blocked: true}`, and so does
// every call until a fresh instance has the vaults and the policy of the last call that succeeded.

const BLOCKED = (error) => ({ ok: false, blocked: true, error });
const SUCCESS = 0;
const BAD_DESCRIPTOR = 8;
const UNSUPPORTED = 52;
const RANDOM_LIMIT = 65536;

/** Requests that can add or remove a value in a vault. */
const CHANGES_VAULT = new Set(["protect", "load", "import", "forget"]);

function systemInterface(imports, memory) {
  const view = () => new DataView(memory().buffer);
  const known = {
    clock_time_get(_clock, _precision, result) {
      view().setBigUint64(result, BigInt(Math.round(Date.now() * 1000)) * 1000n, true);
      return SUCCESS;
    },
    clock_res_get(_clock, result) {
      view().setBigUint64(result, 1000000n, true);
      return SUCCESS;
    },
    random_get(address, length) {
      for (let done = 0; done < length; done += RANDOM_LIMIT) {
        const count = Math.min(RANDOM_LIMIT, length - done);
        crypto.getRandomValues(new Uint8Array(memory().buffer, address + done, count));
      }
      return SUCCESS;
    },
    // Output would be a crash message, which could quote the text. It is counted and dropped.
    fd_write(_descriptor, vectors, count, result) {
      let total = 0;
      for (let index = 0; index < count; index++) {
        total += view().getUint32(vectors + 8 * index + 4, true);
      }
      view().setUint32(result, total, true);
      return SUCCESS;
    },
    environ_sizes_get(count, size) {
      view().setUint32(count, 0, true);
      view().setUint32(size, 0, true);
      return SUCCESS;
    },
    args_sizes_get(count, size) {
      return known.environ_sizes_get(count, size);
    },
    environ_get: () => SUCCESS,
    args_get: () => SUCCESS,
    sched_yield: () => SUCCESS,
    proc_exit() {
      throw new Error("The engine stopped");
    },
  };
  const result = {};
  for (const { module, name, kind } of imports) {
    if (kind !== "function") throw new Error(`Unexpected import ${module}.${name}`);
    const missing = /^(fd|path)_/.test(name) ? BAD_DESCRIPTOR : UNSUPPORTED;
    (result[module] ??= {})[name] = known[name] ?? (() => missing);
  }
  return result;
}

async function compile(source) {
  source = await source;
  if (source instanceof WebAssembly.Module) return source;
  if (typeof Response !== "undefined" && source instanceof Response) {
    if (!source.ok) throw new Error(`The engine could not be read (${source.status})`);
    source = await source.arrayBuffer();
  }
  return WebAssembly.compile(source);
}

export async function createEngine(source) {
  const module = await compile(source);
  const imports = WebAssembly.Module.imports(module);
  const encoder = new TextEncoder();
  const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
  let exports = null;
  let restarts = 0;
  /** What a new instance needs: the vault of each session and the policy. */
  const vaults = new Map();
  let configuration = null;

  const ask = (request) => {
    const bytes = encoder.encode(JSON.stringify(request));
    const input = exports.safe_paste_alloc(bytes.length) >>> 0;
    new Uint8Array(exports.memory.buffer, input, bytes.length).set(bytes);
    const packed = BigInt.asUintN(64, exports.safe_paste_call(input, bytes.length));
    exports.safe_paste_free(input);
    const address = Number(packed >> 32n);
    const length = Number(packed & 0xffffffffn);
    const answer = decoder.decode(new Uint8Array(exports.memory.buffer, address, length));
    exports.safe_paste_free(address);
    return JSON.parse(answer);
  };

  // Asynchronous, because browsers refuse to create a large instance at once on a page's main thread.
  const start = async () => {
    let memory = null;
    const instance = await WebAssembly.instantiate(module, systemInterface(imports, () => memory));
    memory = instance.exports.memory;
    instance.exports._initialize();
    exports = instance.exports;
    // A policy that is refused leaves the strictest behaviour, which is what held before.
    if (configuration) ask(configuration);
    for (const [session, vault] of vaults) {
      if (!ask({ op: "import", session, vault }).ok) throw new Error("The vault was refused");
    }
  };
  await start();

  /** Resolves to whether the engine runs. */
  let ready = Promise.resolve(true);
  const crashed = () => {
    exports = null;
    restarts += 1;
    ready = start().then(() => true, () => {
      exports = null;
      return false;
    });
  };

  return {
    /** How often the module crashed and was started again. */
    get restarts() {
      return restarts;
    },

    get ready() {
      return ready;
    },

    call(request) {
      if (!exports) return BLOCKED("engine not running");
      try {
        const answer = ask(request);
        const session = request.session ?? "default";
        if (request.op === "configure") configuration = structuredClone(request);
        if (CHANGES_VAULT.has(request.op) && answer.ok) {
          vaults.set(session, ask({ op: "export", session }).vault);
        }
        return answer;
      } catch {
        // The message of a crash may quote the text, so it is not passed on.
        crashed();
        return BLOCKED("engine stopped");
      }
    },
  };
}
