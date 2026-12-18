importScripts("/sable/src/sbl.js");

onmessage = async ({ data }) => {
  try {
    postMessage((await sbl).eval(data.source, data.max_steps));
  } catch (e) {
    postMessage({ ok: false, text: "err: " + e.message, crashed: true });
  }
};
