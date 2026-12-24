// WASI preview 1 over a file system in memory: enough to run a compiler.
// The program sees one directory, and nothing outside of it exists.

const encoder = new TextEncoder();
const decoder = new TextDecoder();

const OK = 0, BADF = 8, EXIST = 20, INVAL = 28, ISDIR = 31, NOENT = 44, NOSYS = 52, NOTDIR = 54, NOTEMPTY = 55, SPIPE = 70;
const CHARACTER_DEVICE = 2, DIRECTORY = 3, REGULAR_FILE = 4;
const CREATE = 1, DIRECTORY_ONLY = 2, EXCLUSIVE = 4, TRUNCATE = 8;

// Files and directories are numbered as inodes are. A copy keeps its number
// until it is written to: the compiler takes a file whose number, size, and
// time are the same for unchanged, and does not read it again.
let lastNumber = 0;

export class File {
  number = ++lastNumber;

  constructor(data = new Uint8Array(0)) {
    this.data = data;
    this.size = data.length;
    this.shared = false; // whether another copy uses the same bytes
  }

  copy() {
    const file = new File(this.data);
    file.number = this.number;
    file.size = this.size;
    file.shared = this.shared = true;
    return file;
  }

  bytes() {
    return this.data.subarray(0, this.size);
  }

  // Makes room for `size` bytes that belong to this file alone.
  #reserve(size) {
    if (!this.shared && size <= this.data.length) return;
    const data = new Uint8Array(size <= this.data.length ? this.data.length : Math.max(size, this.data.length * 2, 4096));
    data.set(this.bytes());
    this.data = data;
    if (this.shared) this.number = ++lastNumber;
    this.shared = false;
  }

  write(at, bytes) {
    this.#reserve(at + bytes.length);
    this.data.set(bytes, at);
    this.size = Math.max(this.size, at + bytes.length);
  }

  resize(size) {
    this.#reserve(size);
    if (size < this.size) this.data.fill(0, size, this.size);
    this.size = size;
  }
}

export class Directory {
  number = ++lastNumber;
  entries = new Map();

  // The files share their bytes with the original until one is written to.
  copy() {
    const directory = new Directory();
    directory.number = this.number;
    for (const [name, node] of this.entries) directory.entries.set(name, node.copy());
    return directory;
  }

  // Creates the directories on the way.
  put(path, node) {
    const names = path.split("/");
    const last = names.pop();
    let at = this;
    for (const name of names) {
      if (!at.entries.has(name)) at.entries.set(name, new Directory());
      at = at.entries.get(name);
    }
    at.entries.set(last, node);
  }

  get(path) {
    const trail = [this];
    for (const name of path.split("/")) {
      if (name === "" || name === ".") continue;
      if (name === "..") {
        if (trail.length > 1) trail.pop();
        continue;
      }
      const next = trail.at(-1) instanceof Directory ? trail.at(-1).entries.get(name) : undefined;
      if (!next) return undefined;
      trail.push(next);
    }
    return trail.at(-1);
  }

  // The directory that holds the last name of `path`, and that name.
  parent(path) {
    const names = path.split("/").filter((name) => name !== "" && name !== ".");
    const name = names.pop();
    const directory = this.get(names.join("/"));
    return directory instanceof Directory && name ? [directory.entries, name] : [];
  }
}

class Exit {
  constructor(code) {
    this.code = code;
  }
}

// Runs a compiled module until it exits. Returns its exit code and what it
// wrote to standard output and error.
export function run(module, { args, env = {}, root }) {
  const terminal = { terminal: true };
  const files = [terminal, terminal, terminal, { node: root, position: 0 }];
  const output = [];
  let memory;

  const view = () => new DataView(memory.buffer);
  const slice = (at, length) => new Uint8Array(memory.buffer, at, length);
  const text = (at, length) => decoder.decode(slice(at, length));
  const setSize = (at, value) => view().setUint32(at, value, true);

  const type = (node) => (node instanceof Directory ? DIRECTORY : REGULAR_FILE);

  const strings = (list) => {
    const encoded = list.map((item) => encoder.encode(`${item}\0`));
    return {
      sizes(count, size) {
        setSize(count, encoded.length);
        setSize(size, encoded.reduce((sum, item) => sum + item.length, 0));
        return OK;
      },
      get(pointers, buffer) {
        for (const item of encoded) {
          setSize(pointers, buffer);
          slice(buffer, item.length).set(item);
          pointers += 4;
          buffer += item.length;
        }
        return OK;
      },
    };
  };
  const argStrings = strings(args);
  const envStrings = strings(Object.entries(env).map(([key, value]) => `${key}=${value}`));

  const stat = (at, node) => {
    slice(at, 64).fill(0);
    const out = view();
    out.setBigUint64(at, 1n, true);
    if (node) out.setBigUint64(at + 8, BigInt(node.number), true);
    out.setUint8(at + 16, node ? type(node) : CHARACTER_DEVICE);
    out.setBigUint64(at + 24, 1n, true);
    out.setBigUint64(at + 32, BigInt(node?.size ?? 0), true);
    // Times stand still. Compilers also compare contents.
    for (const time of [40, 48, 56]) out.setBigUint64(at + time, 1_000_000_000n, true);
    return OK;
  };

  // Calls `each` with every buffer of a list of them, and adds up the results.
  const transfer = (list, count, total, each) => {
    const lists = view();
    let sum = 0;
    for (let i = 0; i < count; i++) {
      sum += each(slice(lists.getUint32(list + i * 8, true), lists.getUint32(list + i * 8 + 4, true)), sum);
    }
    setSize(total, sum);
    return sum;
  };
  const read = (file, from, list, count, total) =>
    transfer(list, count, total, (buffer, done) => {
      const bytes = file.bytes().subarray(from + done, from + done + buffer.length);
      buffer.set(bytes);
      return bytes.length;
    });
  const write = (file, from, list, count, total) =>
    transfer(list, count, total, (buffer, done) => {
      file.write(from + done, buffer);
      return buffer.length;
    });

  // Finds the open file `fd`, then runs `then` if it is of the right kind.
  const withFile = (fd, then) => {
    const file = files[fd];
    if (!file) return BADF;
    if (file.node instanceof Directory) return ISDIR;
    return then(file);
  };
  const withDirectory = (fd, then) => {
    const file = files[fd];
    if (!file) return BADF;
    return file.node instanceof Directory ? then(file.node) : NOTDIR;
  };

  const calls = {
    args_sizes_get: argStrings.sizes,
    args_get: argStrings.get,
    environ_sizes_get: envStrings.sizes,
    environ_get: envStrings.get,
    clock_res_get(_clock, at) {
      view().setBigUint64(at, 1000n, true);
      return OK;
    },
    clock_time_get(clock, _precision, at) {
      const milliseconds = clock === 0 ? Date.now() : performance.now();
      view().setBigUint64(at, BigInt(Math.round(milliseconds * 1e6)), true);
      return OK;
    },
    random_get(at, length) {
      for (let done = 0; done < length; done += 65536) crypto.getRandomValues(slice(at + done, Math.min(65536, length - done)));
      return OK;
    },
    proc_exit(code) {
      throw new Exit(code);
    },
    sched_yield: () => OK,

    fd_prestat_get(fd, at) {
      if (fd !== 3) return BADF;
      setSize(at, 0);
      setSize(at + 4, 1);
      return OK;
    },
    fd_prestat_dir_name(_fd, at) {
      slice(at, 1).set(encoder.encode("."));
      return OK;
    },
    fd_fdstat_get(fd, at) {
      const file = files[fd];
      if (!file) return BADF;
      slice(at, 24).fill(0);
      view().setUint8(at, file.node ? type(file.node) : CHARACTER_DEVICE);
      view().setBigUint64(at + 8, 0x1fffffffn, true);
      view().setBigUint64(at + 16, 0x1fffffffn, true);
      return OK;
    },
    fd_fdstat_set_flags: () => OK,
    fd_filestat_get: (fd, at) => (files[fd] ? stat(at, files[fd].node) : BADF),
    fd_filestat_set_size: (fd, size) =>
      withFile(fd, ({ node }) => {
        node.resize(Number(size));
        return OK;
      }),
    fd_filestat_set_times: () => OK,
    fd_sync: () => OK,
    fd_datasync: () => OK,
    fd_advise: () => OK,
    fd_close(fd) {
      if (!files[fd]) return BADF;
      files[fd] = undefined;
      return OK;
    },
    fd_seek: (fd, offset, whence, at) =>
      withFile(fd, (file) => {
        if (file.terminal) return SPIPE;
        file.position = Number(offset) + [0, file.position, file.node.size][whence];
        view().setBigUint64(at, BigInt(file.position), true);
        return OK;
      }),
    fd_read: (fd, list, count, total) =>
      withFile(fd, (file) => {
        if (file.terminal) setSize(total, 0);
        else file.position += read(file.node, file.position, list, count, total);
        return OK;
      }),
    fd_pread: (fd, list, count, offset, total) =>
      withFile(fd, ({ node }) => {
        read(node, Number(offset), list, count, total);
        return OK;
      }),
    fd_write: (fd, list, count, total) =>
      withFile(fd, (file) => {
        if (file.terminal) {
          transfer(list, count, total, (buffer) => {
            output.push(buffer.slice());
            return buffer.length;
          });
        } else file.position += write(file.node, file.position, list, count, total);
        return OK;
      }),
    fd_pwrite: (fd, list, count, offset, total) =>
      withFile(fd, ({ node }) => {
        write(node, Number(offset), list, count, total);
        return OK;
      }),
    fd_readdir: (fd, buffer, length, cookie, total) =>
      withDirectory(fd, ({ entries }) => {
        let used = 0;
        let next = Number(cookie);
        for (const [name, node] of [...entries].slice(next)) {
          if (used === length) break;
          const encoded = encoder.encode(name);
          const entry = new Uint8Array(24 + encoded.length);
          const out = new DataView(entry.buffer);
          out.setBigUint64(0, BigInt(++next), true);
          out.setBigUint64(8, BigInt(node.number), true);
          out.setUint32(16, encoded.length, true);
          out.setUint8(20, type(node));
          entry.set(encoded, 24);
          const fits = entry.subarray(0, length - used);
          slice(buffer + used, fits.length).set(fits);
          used += fits.length;
        }
        setSize(total, used);
        return OK;
      }),

    path_open: (fd, _lookup, path, length, flags, _rights, _inherited, _fdFlags, at) =>
      withDirectory(fd, (directory) => {
        const name = text(path, length);
        let node = directory.get(name);
        if (!node) {
          if (!(flags & CREATE)) return NOENT;
          const [entries, last] = directory.parent(name);
          if (!entries) return NOENT;
          node = new File();
          entries.set(last, node);
        } else if (flags & CREATE && flags & EXCLUSIVE) return EXIST;
        if (flags & DIRECTORY_ONLY && !(node instanceof Directory)) return NOTDIR;
        if (flags & TRUNCATE && node instanceof File) node.resize(0);
        let free = 4;
        while (files[free]) free += 1;
        files[free] = { node, position: 0 };
        setSize(at, free);
        return OK;
      }),
    path_filestat_get: (fd, _flags, path, length, at) =>
      withDirectory(fd, (directory) => {
        const node = directory.get(text(path, length));
        return node ? stat(at, node) : NOENT;
      }),
    path_create_directory: (fd, path, length) =>
      withDirectory(fd, (directory) => {
        const name = text(path, length);
        if (directory.get(name)) return EXIST;
        const [entries, last] = directory.parent(name);
        if (!entries) return NOENT;
        entries.set(last, new Directory());
        return OK;
      }),
    path_rename: (fd, path, length, toFd, toPath, toLength) =>
      withDirectory(fd, (from) =>
        withDirectory(toFd, (to) => {
          const [entries, name] = from.parent(text(path, length));
          const [toEntries, toName] = to.parent(text(toPath, toLength));
          if (!entries?.has(name) || !toEntries) return NOENT;
          if (toEntries.get(toName)?.entries?.size) return NOTEMPTY;
          const node = entries.get(name);
          entries.delete(name);
          toEntries.set(toName, node);
          return OK;
        }),
      ),
    path_unlink_file: (fd, path, length) =>
      withDirectory(fd, (directory) => {
        const [entries, name] = directory.parent(text(path, length));
        if (entries?.get(name) instanceof Directory) return ISDIR;
        return entries?.delete(name) ? OK : NOENT;
      }),
    path_remove_directory: (fd, path, length) =>
      withDirectory(fd, (directory) => {
        const [entries, name] = directory.parent(text(path, length));
        const node = entries?.get(name);
        if (!node) return NOENT;
        if (!(node instanceof Directory)) return NOTDIR;
        if (node.entries.size) return NOTEMPTY;
        entries.delete(name);
        return OK;
      }),
    path_readlink: () => INVAL,
  };

  const imports = {};
  for (const { module: from, name } of WebAssembly.Module.imports(module)) {
    (imports[from] ??= {})[name] = calls[name] ?? (() => NOSYS);
  }
  const instance = new WebAssembly.Instance(module, imports);
  memory = instance.exports.memory;
  let code = 0;
  try {
    instance.exports._start();
  } catch (error) {
    if (!(error instanceof Exit)) throw error;
    code = error.code;
  }
  return { code, output: output.map((bytes) => decoder.decode(bytes, { stream: true })).join("") };
}
