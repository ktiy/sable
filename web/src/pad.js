let $ = id => document.getElementById(id);
let MAX_STEPS = 4294967295;
let MAX_MS = 10000;
let PREFIX = "\\";
let MODS = new Set(["Shift","Control","Alt","Meta","AltGraph","CapsLock"]);
let [source,hl,result,run_btn,stat,bar] =
    ["src","hl","result","run","status","glyphs"].map($);

let keys = glyph_keys.map((k,i) => k=='‿'?null:k);
let keymap = Object.fromEntries(keys.flatMap((k,i)=>k?[[k,glyphs[i]]]:[]));

let insert = g => {
  src.setRangeText(g, src.selectionStart, src.selectionEnd, "end");
  src.dispatchEvent(new Event("input"));
};

let bs = false; //backslash
let bs_set = p => src.classList.toggle("pending", bs = p);

source.addEventListener("keydown", ev => {
  if (bs) {
    if (MODS.has(ev.key)) return;
    bs_set(false);

    if (ev.key === "Escape") return ev.preventDefault();
    const g = ev.key == PREFIX ? PREFIX : keymap[ev.key];
    if (g) ev.preventDefault();
    insert(g || PREFIX);
  } else if (ev.key == PREFIX && !(ev.ctrlKey || ev.metaKey || ev.altKey)) {
    ev.preventDefault();
    bs_set(true);
  } else if (ev.key == "Enter" && ev.ctrlKey) {
    ev.preventDefault();
    run();
  }
});

const links = glyphs.map((g,i) => {
  const a = document.createElement("a");
  a.href = "#";
  a.onmousedown = ev => ev.preventDefault();
  a.onclick = ev => {
    ev.preventDefault();
    insert(g);
    src.focus();
  };
  return a;
});
bar.append(...links);

let hl_wasm = null;

const paint = (el, s) => {
  const r = hl_wasm?.highlight(s);
  r?.ok ? el.innerHTML = r.text : el.textContent = s;
};

let sync = () => {
  hl.scrollTop = src.scrollTop;
  hl.scrollLeft = src.scrollLeft;
};
let refresh = () => {
  paint(hl, src.value + "\n");
  sync();
};
let redraw = () => {
  links.forEach((a, i) => paint(a, glyphs[i]));
  refresh();
};

src.addEventListener("input", refresh);
src.addEventListener("scroll", sync);
new ResizeObserver(sync).observe(src);

sbl.then(a => { hl_wasm = a; redraw(); }).catch(() => {});
redraw();

let worker;
const restart = () => {
  worker?.terminate();
  worker = new Worker("/sable/src/worker.js");
};
restart();

const run_program = text => new Promise(resolve => {
  const timer = setTimeout(() => {
    restart();
    resolve({ ok: false, text: "timed out" });
  }, MAX_MS);

  worker.onmessage = ({ data }) => {
    clearTimeout(timer);
    if (data.crashed) restart();
    resolve(data);
  };
  worker.postMessage({ source: text, max_steps: MAX_STEPS });
});

const run = async () => {
  if (run_btn.disabled) return;
  run_btn.disabled = true;
  stat.textContent = "Running";

  const { ok, text } = await run_program(src.value);

  result.textContent = text;
  result.className = ok ? "" : "err";
  stat.textContent = ok ? "OK" : "Error";
  run_btn.disabled = false;
};

run_btn.onclick = run;
run_btn.disabled = false;
stat.textContent = "Ready";
