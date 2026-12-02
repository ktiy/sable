const $ = id => document.getElementById(id);

const MAX_INTERPRETER_STEPS = 4294967295;
const MAX_TIME_MS = 10000;

const source = $("src");
const hl = $("hl");
const result = $("result");
const run_button = $("run");
const status = $("status");

function insert(g) {
  source.setRangeText(g, source.selectionStart, source.selectionEnd, 'end');
  source.dispatchEvent(new Event('input', { bubbles: true }));
}

let glyphs = Array.from("∅∘.,~⫦⊪+-×÷*|↧↥¬=≠>≥<≤∧∨□↓↑Ρ/⊂∊⌢ιρ⧻△▽ˊ¨⍤ˋ‿⋄←_%⎕");
let keys   = Array.from("nc   oO  +-  mM  = > <&|pdtS eEjislrR1234_;[¯ @")
  .map((k,i) => k==' '?null:k=='_'?' ':k);

const keymap = Object.fromEntries(
  keys
    .map((k,i) => [k, glyphs[i]])
    .filter(([, g]) => g)
);

const prefix = '\\';
let pending = false;
source.addEventListener("keydown", ev => {
  if (pending) {
    if (ev.ctrlKey || ev.metaKey || ev.altKey) {
      return;
    }
    pending = false;
    source.classList.remove("pending");
    if (ev.key === "Escape") {
      ev.preventDefault();
      return;
    }
    if (ev.key === prefix) {
      ev.preventDefault();
      insert(prefix);
      return;
    }

    const g = keymap[ev.key];
    if (g) {
       ev.preventDefault();
       insert(g);
       return;
    }
    insert(prefix);
    return;
  }

  if (ev.key == prefix
      && !ev.ctrlKey
      && !ev.metaKey
      && !ev.altKey) {
      ev.preventDefault();
    pending = true;
    source.classList.add("pending");
  }

  if (ev.key === "Enter" && ev.ctrlKey) {
    ev.preventDefault();
    run();
  }
});
const container = $("glyphs");

glyphs.forEach((g, i) => {
  const a = document.createElement('a');
  a.textContent = g;
  a.href = '#';

  let key = keys[i];
  let k = key ? '\n\\'+key : '';
  a.title = g + k;

  a.onmousedown = ev => ev.preventDefault();

  a.onclick = ev => {
    ev.preventDefault();
    insert(g);
    source.focus();
  };

  container.append(a);
});

let hl_wasm = null;

fetch("sbl.wasm")
    .then(r => r.arrayBuffer())
    .then(b => WebAssembly.instantiate(b, {}))
    .then(({ instance }) => { hl_wasm = instance.exports; refresh(); })
    .catch(() => {});

function highlight(text) {
  const bytes = new TextEncoder().encode(text);
  const ptr = hl_wasm.alloc(bytes.length);
  new Uint8Array(hl_wasm.memory.buffer, ptr, bytes.length).set(bytes);
  const ok = hl_wasm.sbl_highlight(ptr, bytes.length);
  hl_wasm.free(ptr, bytes.length);
  if (!ok) return null;

  const res = new Uint8Array(
    hl_wasm.memory.buffer,
    hl_wasm.sbl_result_ptr(),
    hl_wasm.sbl_result_len(),
  );
  return new TextDecoder().decode(res);
}

function refresh() {
  const text = source.value + "\n";
  const html = hl_wasm ? highlight(text) : null;
  if (html === null) { hl.textContent = text; }
  else { hl.innerHTML = html; }
  sync();
}

function sync() {
  hl.scrollTop = source.scrollTop;
  hl.scrollLeft = source.scrollLeft;
}

source.addEventListener("input", refresh);
source.addEventListener("scroll", sync);
new ResizeObserver(sync).observe(source);
refresh();

let worker = new Worker("worker.js");

function restart_worker() {
  worker.terminate();
  worker = new Worker("worker.js");
}

function run_program(text) {
  return new Promise((resolve) => {
    const timer = setTimeout(() => {
      restart_worker();
      resolve({ ok: false, text: "timed out" });
    }, MAX_TIME_MS)

    worker.onmessage = ({ data }) => {
      clearTimeout(timer);
      if (data.crashed) restart_worker();
      resolve(data);
    };

    worker.postMessage({ source: text, max_steps: MAX_INTERPRETER_STEPS });
  });
}

async function run() {
  if (run_button.disabled) return;

  run_button.disabled = true;
  status.textContent = "Running";

  const { ok, text } = await run_program(source.value);

  result.textContent = text;
  result.className = ok ? "" : "err";
  status.textContent = ok ? "OK" : "Error";

  run_button.disabled = false;
}

run_button.onclick = run;
run_button.disabled = false;
status.textContent = "Ready";
