const sbl = fetch("/sable/dat/sbl.wasm")
  .then(r => r.arrayBuffer())
  .then(b => WebAssembly.instantiate(b, {}))
  .then(({ instance: { exports: x } }) => {
    const enc = new TextEncoder(), dec = new TextDecoder();
    const call = (f, s, ...args) => {
      const b = enc.encode(s), n = BigInt(b.length), p = x.alloc(n);
      new Uint8Array(x.memory.buffer, Number(p), b.length).set(b);
      const ok = x[f](p, n, ...args);
      x.free(p, n);
      const res = Number(x.sbl_result_ptr());
      const len = Number(x.sbl_result_len());
      const r = new Uint8Array(x.memory.buffer, res, len);
      return { ok: !!ok, text: dec.decode(r) };
    };
    return {
      eval: (s, max_steps) => call("sbl_eval", s, max_steps),
      highlight: s => call("sbl_highlight", s),
    };
  });
