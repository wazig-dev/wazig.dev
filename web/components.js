// The page's side of component-worker.js: loads components, asks for frames,
// and restarts the worker without a component that hangs.

const HANG_MS = 4000;

export class Components {
  #worker = null;
  #bytes = new Map(); // what each component was loaded from, for a restart
  #loading = new Map(); // id -> { resolve, reject }
  #running = 0;
  #seq = 0;
  #spare = null; // the last frame's buffer, to fill again
  #waiting = false;
  #deadline = null;
  #alive = false; // whether this worker has said anything yet
  #events;

  // events: frame(bytes), failed(id, message)
  constructor(events) {
    this.#events = events;
    this.#start();
    document.addEventListener("visibilitychange", () => this.#watch());
  }

  // Resolves to what the component says about itself.
  load(id, bytes) {
    this.#bytes.set(id, bytes);
    return new Promise((resolve, reject) => {
      this.#loading.set(id, { resolve, reject });
      this.#worker.postMessage({ type: "load", id, bytes });
      this.#watch();
    });
  }

  unload(id) {
    this.#bytes.delete(id);
    this.#worker.postMessage({ type: "unload", id });
  }

  // Asks for a frame. Only one is in flight at a time.
  tick(frame) {
    if (this.#waiting) return false;
    this.#waiting = true;
    this.#seq += 1;
    const buffer = this.#spare;
    this.#spare = null;
    this.#worker.postMessage({ type: "tick", seq: this.#seq, frame, buffer }, buffer ? [buffer] : []);
    this.#watch();
    return true;
  }

  #start() {
    this.#alive = false;
    this.#worker = new Worker(new URL("./component-worker.js", import.meta.url), { type: "module" });
    this.#worker.onmessage = ({ data }) => this.#receive(data);
    this.#worker.onerror = (event) => {
      event.preventDefault();
      this.#restart(event.message || "The component worker could not start");
    };
    for (const [id, bytes] of this.#bytes) this.#worker.postMessage({ type: "load", id, bytes });
  }

  #receive(message) {
    this.#alive = true;
    switch (message.type) {
      case "enter":
        this.#running = message.id;
        this.#watch();
        break;
      case "loaded":
        this.#loading.get(message.id)?.resolve(message.info);
        this.#loading.delete(message.id);
        this.#watch();
        break;
      case "failed":
        this.#fail(message.id, message.message);
        this.#watch();
        break;
      case "frame":
        this.#waiting = false;
        if (message.seq === this.#seq) this.#events.frame(new Uint8Array(message.buffer, 0, message.size));
        this.#spare = message.buffer;
        this.#watch();
        break;
    }
  }

  #fail(id, message) {
    this.#bytes.delete(id);
    const loading = this.#loading.get(id);
    this.#loading.delete(id);
    if (loading) loading.reject(new Error(message));
    else this.#events.failed(id, message);
  }

  // Every message from the worker shows that it is alive. A hidden tab may be
  // paused by the browser, so nothing is timed there.
  #watch() {
    clearTimeout(this.#deadline);
    this.#deadline = null;
    if (document.hidden || !(this.#waiting || this.#loading.size)) return;
    this.#deadline = setTimeout(() => this.#restart("It took too long, so it was stopped"), HANG_MS);
  }

  #restart(message) {
    this.#worker.terminate();
    clearTimeout(this.#deadline);
    // The frame that was asked for will not come. An empty one takes its
    // place, or the app would wait for it forever.
    if (this.#waiting) this.#events.frame(new Uint8Array(16));
    this.#waiting = false;
    this.#spare = null;
    const culprit = this.#running;
    this.#running = 0;
    if (culprit) this.#fail(culprit, message);
    else for (const id of [...this.#loading.keys()]) this.#fail(id, message);
    // A worker that never started would not start the next time either.
    if (this.#alive) this.#start();
  }
}
