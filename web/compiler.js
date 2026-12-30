// The page's side of compiler-worker.js. The worker, and with it the
// download, only starts with the first compilation.

const LIMIT_MS = 60_000;

export class Compiler {
  #worker = null;

  // onProgress gets a number from 0 to 1 while the compiler downloads.
  // Resolves to { bytes, milliseconds } or { errors }.
  compile(source, onProgress) {
    this.#worker ??= new Worker(new URL("./compiler-worker.js", import.meta.url), { type: "module" });
    const worker = this.#worker;
    return new Promise((resolve, reject) => {
      let limit;
      // Source code can keep a compiler busy forever.
      const fail = (message) => {
        clearTimeout(limit);
        worker.terminate();
        this.#worker = null;
        reject(new Error(message));
      };
      const wait = () => {
        clearTimeout(limit);
        limit = setTimeout(() => fail("The compiler took too long, so it was stopped"), LIMIT_MS);
      };
      worker.onerror = (event) => {
        event.preventDefault();
        fail(event.message || "The compiler could not start");
      };
      worker.onmessage = ({ data }) => {
        if (data.type === "progress") {
          onProgress(data.progress);
          return wait();
        }
        clearTimeout(limit);
        if (data.type === "failed") fail(data.message);
        else resolve(data);
      };
      worker.postMessage({ type: "compile", source });
      wait();
    });
  }
}
