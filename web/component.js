// Instantiates a WebAssembly component from its binary, as far as visual
// components need: records, lists, strings, enums, numbers, and functions
// lifted and lowered with the Canonical ABI. Browsers can only run core modules.
//
// Adapted from the knots playground (MIT, see public/licenses.txt).

const textDecoder = new TextDecoder("utf-8");
const textEncoder = new TextEncoder();

const WASM_MAGIC = [0x00, 0x61, 0x73, 0x6d];
const COMPONENT_PREAMBLE = [0x0d, 0x00, 0x01, 0x00];
const SHAPE_BYTE_STRIDE = 48;

class BinaryReader {
  constructor(bytes, pos = 0, end = bytes.byteLength) {
    this.bytes = bytes;
    this.pos = pos;
    this.end = end;
  }

  remaining() {
    return this.end - this.pos;
  }

  readByte() {
    if (this.pos >= this.end) throw new Error("Unexpected EOF in component binary");
    return this.bytes[this.pos++];
  }

  readBytes(len) {
    if (len > this.remaining()) throw new Error("Unexpected EOF reading component slice");
    const slice = this.bytes.subarray(this.pos, this.pos + len);
    this.pos += len;
    return slice;
  }

  readU32Leb() {
    let result = 0;
    let shift = 0;
    for (let i = 0; i < 5; i++) {
      const byte = this.readByte();
      result |= (byte & 0x7f) << shift;
      if ((byte & 0x80) === 0) return result >>> 0;
      shift += 7;
    }
    throw new Error("LEB128 u32 overflow");
  }

  readS33Leb() {
    let result = 0;
    let shift = 0;
    let byte = 0;
    for (let i = 0; i < 5; i++) {
      byte = this.readByte();
      result |= (byte & 0x7f) << shift;
      shift += 7;
      if ((byte & 0x80) === 0) break;
    }
    if (shift < 32 && (byte & 0x40) !== 0) {
      result |= ~0 << shift;
    }
    return result;
  }

  readName() {
    const len = this.readU32Leb();
    return textDecoder.decode(this.readBytes(len));
  }

  readExternName() {
    const disc = this.readByte();
    if (disc === 0x00 || disc === 0x01) {
      return this.readName();
    }
    if (disc === 0x02) {
      const base = this.readName();
      const attrCount = this.readU32Leb();
      let versionSuffix = "";
      for (let i = 0; i < attrCount; i++) {
        const attrKind = this.readByte();
        const attrVal = this.readName();
        if (attrKind === 0x01) versionSuffix = attrVal;
      }
      return base + versionSuffix;
    }
    throw new Error(`Unsupported externname discriminant: 0x${disc.toString(16)}`);
  }
}

function parseValType(reader, typeSpace) {
  const b = reader.bytes[reader.pos];
  // Negative 7-bit SLEB128 opcodes (0x64..0x7f) represent primitive WIT value types.
  if (b >= 0x64 && b <= 0x7f) {
    reader.pos += 1;
    switch (b) {
      case 0x7f:
        return { kind: "bool" };
      case 0x7e:
        return { kind: "s8" };
      case 0x7d:
        return { kind: "u8" };
      case 0x7c:
        return { kind: "s16" };
      case 0x7b:
        return { kind: "u16" };
      case 0x7a:
        return { kind: "s32" };
      case 0x79:
        return { kind: "u32" };
      case 0x78:
        return { kind: "s64" };
      case 0x77:
        return { kind: "u64" };
      case 0x76:
        return { kind: "f32" };
      case 0x75:
        return { kind: "f64" };
      case 0x74:
        return { kind: "char" };
      case 0x73:
        return { kind: "string" };
      default:
        return { kind: "prim", opcode: b };
    }
  }
  const idx = reader.readS33Leb();
  if (idx < 0 || idx >= typeSpace.length) {
    throw new Error(`Invalid component valtype index ${idx} (space=${typeSpace.length})`);
  }
  return typeSpace[idx];
}

function parseDefType(reader, typeSpace, outerScopes) {
  const op = reader.bytes[reader.pos];
  if (op === 0x72) {
    // record
    reader.pos += 1;
    const count = reader.readU32Leb();
    const fields = [];
    for (let i = 0; i < count; i++) {
      const name = reader.readName();
      const type = parseValType(reader, typeSpace);
      fields.push({ name, type });
    }
    return { kind: "record", fields };
  }
  if (op === 0x71) {
    // variant
    reader.pos += 1;
    const count = reader.readU32Leb();
    const cases = [];
    for (let i = 0; i < count; i++) {
      const name = reader.readName();
      const hasType = reader.readByte();
      const type = hasType ? parseValType(reader, typeSpace) : null;
      const hasRefines = reader.readByte();
      if (hasRefines) reader.readU32Leb();
      cases.push({ name, type });
    }
    return { kind: "variant", cases };
  }
  if (op === 0x70) {
    // list
    reader.pos += 1;
    const elem = parseValType(reader, typeSpace);
    return { kind: "list", elem };
  }
  if (op === 0x6f) {
    // tuple
    reader.pos += 1;
    const count = reader.readU32Leb();
    const types = [];
    for (let i = 0; i < count; i++) types.push(parseValType(reader, typeSpace));
    return { kind: "tuple", types };
  }
  if (op === 0x6e) {
    // flags
    reader.pos += 1;
    const count = reader.readU32Leb();
    const names = [];
    for (let i = 0; i < count; i++) names.push(reader.readName());
    return { kind: "flags", names };
  }
  if (op === 0x6d) {
    // enum
    reader.pos += 1;
    const count = reader.readU32Leb();
    const cases = [];
    for (let i = 0; i < count; i++) cases.push(reader.readName());
    return { kind: "enum", cases };
  }
  if (op === 0x6b) {
    // option
    reader.pos += 1;
    return { kind: "option", elem: parseValType(reader, typeSpace) };
  }
  if (op === 0x6a) {
    // result
    reader.pos += 1;
    const ok = reader.readByte() ? parseValType(reader, typeSpace) : null;
    const err = reader.readByte() ? parseValType(reader, typeSpace) : null;
    return { kind: "result", ok, err };
  }
  if (op === 0x69 || op === 0x68) {
    // own / borrow handle
    reader.pos += 1;
    return { kind: op === 0x69 ? "own" : "borrow", idx: reader.readU32Leb() };
  }
  if (op === 0x40 || op === 0x43) {
    // func / async func
    reader.pos += 1;
    const paramCount = reader.readU32Leb();
    const params = [];
    for (let i = 0; i < paramCount; i++) {
      const name = reader.readName();
      const type = parseValType(reader, typeSpace);
      params.push({ name, type });
    }
    const resultTag = reader.readByte();
    let result = null;
    if (resultTag === 0x00) {
      result = parseValType(reader, typeSpace);
    } else if (resultTag === 0x01) {
      const namedCount = reader.readU32Leb();
      if (namedCount !== 0) throw new Error("Deprecated named multi-results unsupported");
    } else {
      throw new Error(`Invalid functype result tag: 0x${resultTag.toString(16)}`);
    }
    return { kind: "func", isAsync: op === 0x43, params, result };
  }
  if (op === 0x42) {
    // instancetype
    reader.pos += 1;
    const declCount = reader.readU32Leb();
    const localTypes = [];
    const localInstances = [];
    const exportedTypes = Object.create(null);
    const exportedFuncs = Object.create(null);
    const nextScopes = [{ types: localTypes, instances: localInstances }, ...outerScopes];

    for (let i = 0; i < declCount; i++) {
      const declTag = reader.readByte();
      if (declTag === 0x01) {
        localTypes.push(parseDefType(reader, localTypes, nextScopes));
      } else if (declTag === 0x02) {
        // alias inside instancetype
        const sort = readSort(reader);
        const target = reader.readByte();
        if (target === 0x02) {
          const count = reader.readU32Leb();
          const idx = reader.readU32Leb();
          const scope = nextScopes[count];
          if (sort.kind === "type") localTypes.push(scope.types[idx]);
          else if (sort.kind === "instance") localInstances.push(scope.instances[idx]);
        } else if (target === 0x00) {
          const instIdx = reader.readU32Leb();
          const name = reader.readName();
          const inst = localInstances[instIdx];
          if (sort.kind === "type") localTypes.push(inst?.exportedTypes?.[name] ?? { kind: "opaque" });
        } else {
          throw new Error(`Unsupported alias target 0x${target.toString(16)} in instancetype`);
        }
      } else if (declTag === 0x04) {
        // exportdecl inside instancetype
        const name = reader.readExternName();
        const desc = readExternDesc(reader, localTypes);
        if (desc.kind === "type") {
          const resolved = desc.bound === "eq" ? localTypes[desc.idx] : { kind: "resource", name };
          localTypes.push(resolved);
          exportedTypes[name] = resolved;
        } else if (desc.kind === "func") {
          exportedFuncs[name] = localTypes[desc.idx];
        } else if (desc.kind === "instance") {
          localInstances.push(localTypes[desc.idx]);
        }
      } else {
        throw new Error(`Unsupported instancetype decl tag: 0x${declTag.toString(16)}`);
      }
    }
    return { kind: "instance", exportedTypes, exportedFuncs };
  }
  return parseValType(reader, typeSpace);
}

function readSort(reader) {
  const b = reader.readByte();
  if (b === 0x00) {
    const core = reader.readByte();
    const names = { 0x00: "func", 0x01: "table", 0x02: "memory", 0x03: "global", 0x04: "tag", 0x11: "module", 0x12: "instance" };
    return { space: "core", kind: names[core] ?? `core_${core}` };
  }
  const names = { 0x01: "func", 0x02: "value", 0x03: "type", 0x04: "component", 0x05: "instance" };
  return { space: "component", kind: names[b] ?? `comp_${b}` };
}

function readExternDesc(reader, typeSpace) {
  const tag = reader.readByte();
  switch (tag) {
    case 0x00: {
      const sub = reader.readByte();
      if (sub !== 0x11) throw new Error(`Invalid core externdesc 0x${sub.toString(16)}`);
      return { kind: "core_module", idx: reader.readU32Leb() };
    }
    case 0x01:
      return { kind: "func", idx: reader.readU32Leb() };
    case 0x02: {
      const disc = reader.readByte();
      if (disc === 0x00) return { kind: "value", idx: reader.readU32Leb() };
      return { kind: "value", valType: parseValType(reader, typeSpace) };
    }
    case 0x03: {
      const bound = reader.readByte();
      if (bound === 0x00) return { kind: "type", bound: "eq", idx: reader.readU32Leb() };
      if (bound === 0x01) return { kind: "type", bound: "sub_resource" };
      throw new Error(`Invalid typebound 0x${bound.toString(16)}`);
    }
    case 0x04:
      return { kind: "component", idx: reader.readU32Leb() };
    case 0x05:
      return { kind: "instance", idx: reader.readU32Leb() };
    default:
      throw new Error(`Invalid externdesc 0x${tag.toString(16)}`);
  }
}

function readCanonOpts(reader) {
  const count = reader.readU32Leb();
  const opts = { stringEncoding: "utf8", memory: null, realloc: null, postReturn: null };
  for (let i = 0; i < count; i++) {
    const tag = reader.readByte();
    if (tag === 0x00) opts.stringEncoding = "utf8";
    else if (tag === 0x01) opts.stringEncoding = "utf16";
    else if (tag === 0x02) opts.stringEncoding = "latin1+utf16";
    else if (tag === 0x03) opts.memory = reader.readU32Leb();
    else if (tag === 0x04) opts.realloc = reader.readU32Leb();
    else if (tag === 0x05) opts.postReturn = reader.readU32Leb();
    else if (tag === 0x06) opts.async = true;
    else if (tag === 0x07) opts.callback = reader.readU32Leb();
    else throw new Error(`Unsupported canonopt 0x${tag.toString(16)}`);
  }
  return opts;
}

// ── Canonical ABI layout & lift/lower helpers (knots:visual@0.1.0 fast + generic) ──

function alignTo(offset, align) {
  return (offset + align - 1) & ~(align - 1);
}

function typeLayout(type) {
  if (type._layout) return type._layout;
  let layout;
  switch (type.kind) {
    case "bool":
    case "u8":
    case "s8":
      layout = { size: 1, align: 1, flat: ["i32"] };
      break;
    case "enum":
      layout =
        type.cases.length <= 256
          ? { size: 1, align: 1, flat: ["i32"] }
          : { size: 2, align: 2, flat: ["i32"] };
      break;
    case "u16":
    case "s16":
      layout = { size: 2, align: 2, flat: ["i32"] };
      break;
    case "u32":
    case "s32":
    case "char":
      layout = { size: 4, align: 4, flat: ["i32"] };
      break;
    case "u64":
    case "s64":
      layout = { size: 8, align: 8, flat: ["i64"] };
      break;
    case "f32":
      layout = { size: 4, align: 4, flat: ["f32"] };
      break;
    case "f64":
      layout = { size: 8, align: 8, flat: ["f64"] };
      break;
    case "string":
    case "list":
      layout = { size: 8, align: 4, flat: ["i32", "i32"] };
      break;
    case "record": {
      let size = 0;
      let maxAlign = 1;
      const flat = [];
      const fieldOffsets = [];
      for (const f of type.fields) {
        const fl = typeLayout(f.type);
        size = alignTo(size, fl.align);
        fieldOffsets.push(size);
        size += fl.size;
        if (fl.align > maxAlign) maxAlign = fl.align;
        flat.push(...fl.flat);
      }
      size = alignTo(size, maxAlign);
      layout = { size, align: maxAlign, flat, fieldOffsets };
      break;
    }
    default:
      throw new Error(`Unsupported Canonical ABI type kind: ${type.kind}`);
  }
  type._layout = layout;
  return layout;
}

function loadFromMemory(type, view, bytes, ptr) {
  switch (type.kind) {
    case "bool":
      return bytes[ptr] !== 0;
    case "u8":
    case "enum":
      return bytes[ptr];
    case "s8":
      return view.getInt8(ptr);
    case "u16":
      return view.getUint16(ptr, true);
    case "s16":
      return view.getInt16(ptr, true);
    case "u32":
      return view.getUint32(ptr, true);
    case "s32":
      return view.getInt32(ptr, true);
    case "f32":
      return view.getFloat32(ptr, true);
    case "f64":
      return view.getFloat64(ptr, true);
    case "string": {
      const strPtr = view.getUint32(ptr, true);
      const strLen = view.getUint32(ptr + 4, true);
      if (strLen === 0) return "";
      return textDecoder.decode(bytes.subarray(strPtr, strPtr + strLen));
    }
    case "list": {
      const listPtr = view.getUint32(ptr, true);
      const listLen = view.getUint32(ptr + 4, true);
      if (type.elem.kind === "u8") {
        return bytes.slice(listPtr, listPtr + listLen);
      }
      if (type.elem.kind === "f32") {
        const out = new Float32Array(listLen);
        for (let i = 0; i < listLen; i++) out[i] = view.getFloat32(listPtr + i * 4, true);
        return out;
      }
      const elemLayout = typeLayout(type.elem);
      // Fast raw-bytes carrier for `list<draw-shape>` (stride 48) so composition & host rendering copy raw bytes!
      if (type.elem.kind === "record" && elemLayout.size === SHAPE_BYTE_STRIDE && type.elem.fields.length === 12) {
        return {
          __rawShapes: bytes.slice(listPtr, listPtr + listLen * SHAPE_BYTE_STRIDE),
          length: listLen,
        };
      }
      const arr = new Array(listLen);
      for (let i = 0; i < listLen; i++) {
        arr[i] = loadFromMemory(type.elem, view, bytes, listPtr + i * elemLayout.size);
      }
      return arr;
    }
    case "record": {
      const layout = typeLayout(type);
      const obj = Object.create(null);
      for (let i = 0; i < type.fields.length; i++) {
        const f = type.fields[i];
        obj[f.name] = loadFromMemory(f.type, view, bytes, ptr + layout.fieldOffsets[i]);
      }
      return obj;
    }
    default:
      throw new Error(`Unsupported loadFromMemory type: ${type.kind}`);
  }
}

function storeToMemory(type, val, memory, realloc, ptr) {
  const storeListAndRefresh = (elemType, items) => {
    if (elemType.kind === "u8") {
      const u8 = items instanceof Uint8Array ? items : new Uint8Array(items);
      if (u8.byteLength === 0) return { listPtr: 0, listLen: 0 };
      const listPtr = realloc(0, 0, 1, u8.byteLength) >>> 0;
      new Uint8Array(memory.buffer).set(u8, listPtr);
      return { listPtr, listLen: u8.byteLength };
    }
    if (items && items.__rawShapes instanceof Uint8Array) {
      const raw = items.__rawShapes;
      const count = items.length >>> 0;
      if (count === 0) return { listPtr: 0, listLen: 0 };
      const listPtr = realloc(0, 0, 4, raw.byteLength) >>> 0;
      new Uint8Array(memory.buffer).set(raw, listPtr);
      return { listPtr, listLen: count };
    }
    const elemLayout = typeLayout(elemType);
    const count = items?.length ?? 0;
    if (count === 0) return { listPtr: 0, listLen: 0 };
    const listPtr = realloc(0, 0, elemLayout.align, count * elemLayout.size) >>> 0;
    for (let i = 0; i < count; i++) {
      storeToMemory(elemType, items[i], memory, realloc, listPtr + i * elemLayout.size);
    }
    return { listPtr, listLen: count };
  };

  switch (type.kind) {
    case "bool":
      new Uint8Array(memory.buffer)[ptr] = val ? 1 : 0;
      return;
    case "u8":
    case "enum":
      new Uint8Array(memory.buffer)[ptr] = Number(val) & 0xff;
      return;
    case "u32":
      new DataView(memory.buffer).setUint32(ptr, Number(val) >>> 0, true);
      return;
    case "s32":
      new DataView(memory.buffer).setInt32(ptr, Number(val) | 0, true);
      return;
    case "f32":
      new DataView(memory.buffer).setFloat32(ptr, Number(val), true);
      return;
    case "f64":
      new DataView(memory.buffer).setFloat64(ptr, Number(val), true);
      return;
    case "string": {
      const encoded = textEncoder.encode(String(val ?? ""));
      const strPtr = encoded.byteLength > 0 ? realloc(0, 0, 1, encoded.byteLength) >>> 0 : 0;
      if (encoded.byteLength > 0) new Uint8Array(memory.buffer).set(encoded, strPtr);
      const view = new DataView(memory.buffer);
      view.setUint32(ptr, strPtr, true);
      view.setUint32(ptr + 4, encoded.byteLength, true);
      return;
    }
    case "list": {
      const { listPtr, listLen } = storeListAndRefresh(type.elem, val);
      const view = new DataView(memory.buffer);
      view.setUint32(ptr, listPtr, true);
      view.setUint32(ptr + 4, listLen, true);
      return;
    }
    case "record": {
      const layout = typeLayout(type);
      for (let i = 0; i < type.fields.length; i++) {
        const f = type.fields[i];
        storeToMemory(f.type, val[f.name], memory, realloc, ptr + layout.fieldOffsets[i]);
      }
      return;
    }
    default:
      throw new Error(`Unsupported storeToMemory type: ${type.kind}`);
  }
}

function lowerFlatValue(type, val, memory, realloc, outArgs) {
  switch (type.kind) {
    case "bool":
      outArgs.push(val ? 1 : 0);
      return;
    case "u8":
    case "s8":
    case "u16":
    case "s16":
    case "u32":
    case "s32":
    case "enum":
      outArgs.push(Number(val) | 0);
      return;
    case "f32":
    case "f64":
      outArgs.push(Number(val));
      return;
    case "string": {
      const encoded = textEncoder.encode(String(val ?? ""));
      if (encoded.byteLength === 0) {
        outArgs.push(0, 0);
        return;
      }
      const ptr = realloc(0, 0, 1, encoded.byteLength) >>> 0;
      new Uint8Array(memory.buffer).set(encoded, ptr);
      outArgs.push(ptr | 0, encoded.byteLength | 0);
      return;
    }
    case "list": {
      if (type.elem.kind === "f32") {
        const f32 = val instanceof Float32Array ? val : Float32Array.from(val ?? []);
        if (f32.length === 0) {
          outArgs.push(0, 0);
          return;
        }
        const ptr = realloc(0, 0, 4, f32.byteLength) >>> 0;
        const view = new DataView(memory.buffer);
        for (let i = 0; i < f32.length; i++) view.setFloat32(ptr + i * 4, f32[i], true);
        outArgs.push(ptr | 0, f32.length | 0);
        return;
      }
      const elemLayout = typeLayout(type.elem);
      const count = val?.length ?? 0;
      if (count === 0) {
        outArgs.push(0, 0);
        return;
      }
      const ptr = realloc(0, 0, elemLayout.align, count * elemLayout.size) >>> 0;
      for (let i = 0; i < count; i++) {
        storeToMemory(type.elem, val[i], memory, realloc, ptr + i * elemLayout.size);
      }
      outArgs.push(ptr | 0, count | 0);
      return;
    }
    case "record":
      for (const f of type.fields) {
        lowerFlatValue(f.type, val[f.name], memory, realloc, outArgs);
      }
      return;
    default:
      throw new Error(`Unsupported lowerFlatValue type: ${type.kind}`);
  }
}

function liftFlatArgs(type, flatArgs, cursor, view, bytes) {
  switch (type.kind) {
    case "bool":
      return flatArgs[cursor.i++] !== 0;
    case "u8":
    case "enum":
      return flatArgs[cursor.i++] & 0xff;
    case "u32":
      return flatArgs[cursor.i++] >>> 0;
    case "s32":
      return flatArgs[cursor.i++] | 0;
    case "f32":
    case "f64":
      return Number(flatArgs[cursor.i++]);
    case "string": {
      const ptr = flatArgs[cursor.i++] >>> 0;
      const len = flatArgs[cursor.i++] >>> 0;
      return len === 0 ? "" : textDecoder.decode(bytes.subarray(ptr, ptr + len));
    }
    case "list": {
      const ptr = flatArgs[cursor.i++] >>> 0;
      const len = flatArgs[cursor.i++] >>> 0;
      if (type.elem.kind === "f32") {
        const out = new Float32Array(len);
        for (let i = 0; i < len; i++) out[i] = view.getFloat32(ptr + i * 4, true);
        return out;
      }
      const elemLayout = typeLayout(type.elem);
      const out = new Array(len);
      for (let i = 0; i < len; i++) {
        out[i] = loadFromMemory(type.elem, view, bytes, ptr + i * elemLayout.size);
      }
      return out;
    }
    case "record": {
      const obj = Object.create(null);
      for (const f of type.fields) {
        obj[f.name] = liftFlatArgs(f.type, flatArgs, cursor, view, bytes);
      }
      return obj;
    }
    default:
      throw new Error(`Unsupported liftFlatArgs type: ${type.kind}`);
  }
}

function createCanonLift(coreFunc, funcType, memory, realloc, postReturn) {
  let totalFlatParams = 0;
  for (const p of funcType.params) totalFlatParams += typeLayout(p.type).flat.length;
  const resultLayout = funcType.result ? typeLayout(funcType.result) : null;

  return (...highArgs) => {
    let flatArgs = [];
    if (totalFlatParams <= 16) {
      for (let i = 0; i < funcType.params.length; i++) {
        lowerFlatValue(funcType.params[i].type, highArgs[i], memory, realloc, flatArgs);
      }
    } else {
      throw new Error("Spilled >16 flat params are not supported");
    }

    const rawRet = coreFunc(...flatArgs);
    if (!resultLayout) {
      if (postReturn) postReturn();
      return undefined;
    }

    let lifted;
    if (resultLayout.flat.length <= 1) {
      const view = memory ? new DataView(memory.buffer) : null;
      const bytes = memory ? new Uint8Array(memory.buffer) : null;
      lifted = liftFlatArgs(funcType.result, [rawRet], { i: 0 }, view, bytes);
      if (postReturn) postReturn(rawRet);
    } else {
      const retPtr = rawRet >>> 0;
      const view = new DataView(memory.buffer);
      const bytes = new Uint8Array(memory.buffer);
      lifted = loadFromMemory(funcType.result, view, bytes, retPtr);
      if (postReturn) postReturn(rawRet);
    }
    return lifted;
  };
}

function createCanonLower(compFuncHolder, funcType, memory, realloc) {
  const resultLayout = funcType.result ? typeLayout(funcType.result) : null;
  const indirectResult = resultLayout !== null && resultLayout.flat.length > 1;

  return (...coreArgs) => {
    const fn = typeof compFuncHolder === "function" ? compFuncHolder : compFuncHolder.fn;
    if (typeof fn !== "function") {
      throw new Error("The component called a function that is not linked");
    }
    const view = memory ? new DataView(memory.buffer) : null;
    const bytes = memory ? new Uint8Array(memory.buffer) : null;
    const cursor = { i: 0 };
    const highArgs = [];
    for (const p of funcType.params) {
      highArgs.push(liftFlatArgs(p.type, coreArgs, cursor, view, bytes));
    }
    const retPtr = indirectResult ? coreArgs[cursor.i++] >>> 0 : 0;
    const highRes = fn(...highArgs);
    if (!resultLayout) return undefined;
    if (!indirectResult) {
      const out = [];
      lowerFlatValue(funcType.result, highRes, memory, realloc, out);
      return out[0];
    }
    storeToMemory(funcType.result, highRes, memory, realloc, retPtr);
    return undefined;
  };
}

// ── Instantiating components ──

const CORE_SORTS = ["func", "table", "memory", "global", "tag"];

// What there is of each kind of definition, by index in a component, and by
// name in what an instance exports.
const definitions = (make) => ({ type: make(), func: make(), instance: make(), component: make(), core_module: make() });
const newInstance = () => ({ exported: definitions(() => Object.create(null)) });

function lookUp(space, kind, key) {
  const item = space[kind]?.[key];
  if (item === undefined && kind !== "type") throw new Error(`Unsupported or missing ${kind} in a component: ${key}`);
  return item;
}

const kindOf = ({ space, kind }) => (space === "core" ? `core_${kind}` : kind);

function checkPreamble(bytes) {
  if (bytes.byteLength < 8 || WASM_MAGIC.some((byte, i) => bytes[i] !== byte)) throw new Error("This is not a WebAssembly file");
  if (bytes[4] === 0x01 && bytes[5] === 0x00 && bytes[6] === 0x00 && bytes[7] === 0x00) {
    throw new Error("This is a core WebAssembly module, not a component");
  }
  if (COMPONENT_PREAMBLE.some((byte, i) => bytes[4 + i] !== byte)) {
    throw new Error("This component uses an unsupported version of the binary format");
  }
}

// `imports` maps interface names to their functions. A component that needs
// anything else is refused, so it can reach nothing but what is passed here.
// Returns its exports in the same form, and the names of what it imports.
export async function instantiateComponent(rawBytes, imports = {}) {
  const bytes = rawBytes instanceof Uint8Array ? rawBytes : new Uint8Array(rawBytes);
  const imported = [];
  const { exported } = await instantiate({ bytes, outer: [] }, (name, desc, type) => {
    imported.push(name);
    if (desc.kind === "type") return desc.bound === "eq" ? type : { kind: "resource", name };
    const supplied = desc.kind === "instance" ? (imports[name] ?? {}) : {};
    const wanted = Object.entries(type?.exportedFuncs ?? {});
    if (desc.kind !== "instance" || wanted.some(([func]) => !(func in supplied))) {
      throw new Error(`This component needs ${name}, which this page does not provide`);
    }
    const instance = newInstance();
    Object.assign(instance.exported.type, type.exportedTypes);
    for (const [func, funcType] of wanted) instance.exported.func[func] = { fn: supplied[func], type: funcType };
    return instance;
  });

  const functions = ({ func }) => Object.fromEntries(Object.entries(func).map(([name, { fn }]) => [name, fn]));
  const exports = functions(exported);
  for (const [name, instance] of Object.entries(exported.instance)) exports[name] = functions(instance.exported);
  return { exports, imported };
}

// Runs a component's sections in order. A component can hold others and
// instantiate them: composed ones do, and so do most that export an
// interface. `supply` returns what an import gets, and `outer` has the
// definitions of the components around this one, from the inside out.
async function instantiate({ bytes, outer }, supply) {
  checkPreamble(bytes);
  const space = definitions(() => []);
  const core = { func: [], table: [], memory: [], global: [], tag: [] };
  const coreInstances = [];
  const result = newInstance();
  const scopes = [{ space, types: space.type, instances: space.instance }, ...outer];

  const canonOptions = (sec) => {
    const opts = readCanonOpts(sec);
    const pick = (list, index) => (index === null ? null : list[index]);
    return { memory: pick(core.memory, opts.memory), realloc: pick(core.func, opts.realloc), postReturn: pick(core.func, opts.postReturn) };
  };

  const top = new BinaryReader(bytes, 8);
  while (top.remaining() > 0) {
    const sectionId = top.readByte();
    const sectionBytes = top.readBytes(top.readU32Leb());
    const sec = new BinaryReader(sectionBytes);

    if (sectionId === 0 || sectionId === 3) continue; // custom, and core types, which only modules as values need
    if (sectionId === 1) {
      space.core_module.push(await WebAssembly.compile(sectionBytes));
      continue;
    }
    if (sectionId === 4) {
      space.component.push({ bytes: sectionBytes, outer: scopes });
      continue;
    }

    const count = sec.readU32Leb();
    for (let i = 0; i < count; i++) {
      switch (sectionId) {
        case 2: {
          // core instance
          const kind = sec.readByte();
          if (kind === 0x00) {
            const module = lookUp(space, "core_module", sec.readU32Leb());
            const args = Object.create(null);
            for (let n = sec.readU32Leb(); n > 0; n--) {
              const name = sec.readName();
              const argKind = sec.readByte();
              if (argKind !== 0x12) throw new Error(`Unsupported core instantiate arg kind 0x${argKind.toString(16)}`);
              args[name] = coreInstances[sec.readU32Leb()].exports;
            }
            coreInstances.push(await WebAssembly.instantiate(module, args));
          } else if (kind === 0x01) {
            const exports = Object.create(null);
            for (let n = sec.readU32Leb(); n > 0; n--) {
              const name = sec.readName();
              const sort = sec.readByte();
              if (!CORE_SORTS[sort]) throw new Error(`Unsupported core inline export sort 0x${sort.toString(16)}`);
              exports[name] = core[CORE_SORTS[sort]][sec.readU32Leb()];
            }
            coreInstances.push({ exports });
          } else {
            throw new Error(`Unsupported core instance kind 0x${kind.toString(16)}`);
          }
          break;
        }
        case 5: {
          // instance
          const kind = sec.readByte();
          if (kind === 0x00) {
            const component = lookUp(space, "component", sec.readU32Leb());
            const args = new Map();
            for (let n = sec.readU32Leb(); n > 0; n--) {
              const name = sec.readName();
              const argKind = kindOf(readSort(sec));
              args.set(name, { kind: argKind, item: lookUp(space, argKind, sec.readU32Leb()) });
            }
            space.instance.push(await instantiate(component, (name, desc) => {
              const arg = args.get(name);
              if (arg?.kind !== desc.kind) throw new Error(`A component inside this one does not get ${name}, which it needs`);
              return arg.item;
            }));
          } else if (kind === 0x01) {
            const instance = newInstance();
            for (let n = sec.readU32Leb(); n > 0; n--) {
              const name = sec.readExternName();
              const exportKind = kindOf(readSort(sec));
              const item = lookUp(space, exportKind, sec.readU32Leb());
              instance.exported[exportKind][name] = item;
            }
            space.instance.push(instance);
          } else {
            throw new Error(`Unsupported instance kind 0x${kind.toString(16)}`);
          }
          break;
        }
        case 6: {
          // alias
          const sort = readSort(sec);
          const target = sec.readByte();
          const index = sec.readU32Leb();
          if (target === 0x00) {
            const kind = kindOf(sort);
            const item = lookUp(lookUp(space, "instance", index).exported, kind, sec.readName());
            space[kind].push(item);
          } else if (target === 0x01) {
            const item = coreInstances[index].exports[sec.readName()];
            if (!core[sort.kind]) throw new Error(`Unsupported core alias: ${sort.kind}`);
            core[sort.kind].push(item);
          } else if (target === 0x02) {
            const kind = kindOf(sort);
            space[kind].push(lookUp(scopes[index].space, kind, sec.readU32Leb()));
          } else {
            throw new Error(`Unsupported alias target 0x${target.toString(16)}`);
          }
          break;
        }
        case 7:
          space.type.push(parseDefType(sec, space.type, scopes));
          break;
        case 8: {
          // canonical function
          const op = sec.readByte();
          const sub = sec.readByte();
          const index = sec.readU32Leb();
          if (op === 0x00 && sub === 0x00) {
            const { memory, realloc, postReturn } = canonOptions(sec);
            const type = space.type[sec.readU32Leb()];
            space.func.push({ fn: createCanonLift(core.func[index], type, memory, realloc, postReturn), type });
          } else if (op === 0x01 && sub === 0x00) {
            const { memory, realloc } = canonOptions(sec);
            const func = lookUp(space, "func", index);
            core.func.push(createCanonLower(func, func.type, memory, realloc));
          } else {
            throw new Error(`Unsupported canon op 0x${op.toString(16)}/0x${sub.toString(16)}`);
          }
          break;
        }
        case 10: {
          // import
          const name = sec.readExternName();
          const desc = readExternDesc(sec, space.type);
          const item = supply(name, desc, space.type[desc.idx]);
          space[desc.kind].push(item);
          break;
        }
        case 11: {
          // export
          const name = sec.readExternName();
          const kind = kindOf(readSort(sec));
          const item = lookUp(space, kind, sec.readU32Leb());
          if (sec.readByte() === 0x01) readExternDesc(sec, space.type);
          result.exported[kind][name] = item;
          space[kind].push(item);
          break;
        }
        default:
          throw new Error(`Unsupported component section ${sectionId}`);
      }
    }
  }
  return result;
}
