// Runs wazigi, the Zig compiler as a WebAssembly program, in this worker.
//
// In:   { type: "compile", source }
// Out:  { type: "progress", progress }, from 0 to 1 while it downloads, then
//       { type: "done", bytes, milliseconds } or { type: "errors", errors }
//       or { type: "failed", message }
import { Directory, File, run } from "./wasi.js";

const site = new URL("../", import.meta.url);
let toolchain = null;

// Downloads a file, or takes it from this browser's cache. The files are
// named after their contents, so what is cached is never out of date.
async function fetchFile(cache, url, onProgress) {
  const cached = await cache?.match(url);
  if (cached) return new Uint8Array(await cached.arrayBuffer());
  const response = await fetch(url);
  if (!response.ok) throw new Error(`Downloading the compiler failed: the server answered ${response.status}`);
  const chunks = [];
  for (const reader = response.body.getReader(); ; ) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
    onProgress(value.length);
  }
  const bytes = new Uint8Array(await new Blob(chunks).arrayBuffer());
  // Without room for it, the next visit downloads it again.
  await cache?.put(url, new Response(bytes)).catch(() => {});
  return bytes;
}

async function gunzip(bytes) {
  const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

function unpack(pack) {
  const directory = new Directory();
  const view = new DataView(pack.buffer, pack.byteOffset, pack.byteLength);
  const decoder = new TextDecoder();
  for (let at = 0; at < pack.length; ) {
    const path = at + 8;
    const data = path + view.getUint32(at, true);
    const end = data + view.getUint32(at + 4, true);
    directory.put(decoder.decode(pack.subarray(path, data)), new File(pack.subarray(data, end)));
    at = end;
  }
  return directory;
}

async function text(path) {
  const response = await fetch(new URL(path, site));
  if (!response.ok) throw new Error(`Downloading ${path} failed: the server answered ${response.status}`);
  return new TextEncoder().encode(await response.text());
}

async function load() {
  const manifest = JSON.parse(new TextDecoder().decode(await text("compiler/compiler.json")));
  const parts = [manifest.compiler, manifest.library];
  const urls = parts.map((part) => new URL(`compiler/${part.file}`, site).href);
  const cache = await globalThis.caches?.open("wazigi").catch(() => null);
  for (const { url } of (await cache?.keys()) ?? []) if (!urls.includes(url)) await cache.delete(url);

  const total = parts.reduce((sum, part) => sum + part.size, 0);
  let done = 0;
  const onProgress = (count) => {
    done += count;
    postMessage({ type: "progress", progress: Math.min(0.999, done / total) });
  };
  const [compiler, library, sdk, wit] = await Promise.all([
    fetchFile(cache, urls[0], onProgress).then(gunzip).then((bytes) => WebAssembly.compile(bytes)),
    fetchFile(cache, urls[1], onProgress).then(gunzip).then(unpack),
    text("components/sdk.zig"),
    text("components/visual.wit"),
  ]);
  postMessage({ type: "progress", progress: 1 });

  const root = new Directory();
  root.entries.set("lib", library);
  root.entries.set("cache", new Directory());
  root.entries.set("sdk.zig", new File(sdk));
  root.entries.set("visual.wit", new File(wit));
  return { compiler, root, warm: false };
}

function compile({ compiler, root }, source) {
  const effect = /\.role\s*=\s*\.effect\b/.test(source);
  const exports = ["describe", "render-vector", "render-pixels"].map((name) => `wazig:visual/source@0.1.0#${name}`);
  root.entries.set("main.zig", new File(new TextEncoder().encode(source)));
  const { code, output } = run(compiler, {
    root,
    env: { ZIG_LIB_DIR: "lib", ZIG_GLOBAL_CACHE_DIR: "cache", ZIG_LOCAL_CACHE_DIR: "cache" },
    args: [
      "wazigi", "build-exe",
      "-target", "wasm32-wasip2", "-mcpu", "baseline+simd128", "-Osmall",
      "-mexec-model=reactor", "-fno-entry", "-fsingle-threaded", "--stack", "131072",
      "-fwit-path=visual.wit", `-fwit-world=visual-${effect ? "effect" : "generator"}`,
      "--export=cabi_realloc",
      ...exports.flatMap((name) => [`--export=${name}`, `--export=cabi_post_${name}`]),
      "-femit-bin=out.wasm", "--dep", "sdk", "-Mroot=main.zig", "-Msdk=sdk.zig",
    ],
  });
  return { code, output, bytes: root.get("out.wasm")?.bytes().slice() };
}

onmessage = async ({ data }) => {
  try {
    toolchain ??= await load();
    const started = performance.now();
    // Each run gets a copy, so that the cache does not grow with every
    // change. The first good one is kept: it holds the compiled runtime.
    const root = toolchain.root.copy();
    const { code, output, bytes } = compile({ compiler: toolchain.compiler, root }, data.source);
    if (code !== 0 || !bytes?.length) {
      postMessage({ type: "errors", errors: output.trim() || `The compiler exited with code ${code}` });
      return;
    }
    if (!toolchain.warm) {
      root.entries.delete("out.wasm");
      toolchain.root = root;
      toolchain.warm = true;
    }
    postMessage({ type: "done", bytes, milliseconds: Math.round(performance.now() - started) }, [bytes.buffer]);
  } catch (error) {
    postMessage({ type: "failed", message: error.message });
  }
};
