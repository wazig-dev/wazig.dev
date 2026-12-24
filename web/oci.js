// Loads a component from an OCI registry. Most registries do not let web
// pages read from them, so the copies that this site keeps (`oci/index.json`,
// made by tools/mirror.zig) are looked at first.

const MAX_BYTES = 16 * 1024 * 1024;
const MANIFEST_TYPES = [
  "application/vnd.oci.image.manifest.v1+json",
  "application/vnd.oci.image.index.v1+json",
  "application/vnd.docker.distribution.manifest.v2+json",
];
const WASM_TYPES = ["application/wasm", "application/vnd.wasm.content.layer.v1+wasm"];

// "ghcr.io/owner/name:tag@sha256:…", with or without oci:// before it.
export function parseReference(text) {
  const match = /^(?:oci:\/\/)?([a-z0-9.-]+(?::\d+)?)\/([a-z0-9]+(?:[._/-]+[a-z0-9]+)*)(?::([\w][\w.-]{0,127}))?(?:@(sha256:[a-f0-9]{64}))?$/.exec(text.trim());
  // Names without a dot or port, such as "alpine", mean Docker Hub elsewhere.
  if (!match || !/[.:]/.test(match[1])) {
    throw new Error("This is not a complete reference. It looks like registry.example/owner/component:1.0");
  }
  const [, registry, repository, tag, digest] = match;
  return { registry, repository, tag: tag ?? (digest ? null : "latest"), digest: digest ?? null };
}

async function verify(bytes, digest, what) {
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  const actual = `sha256:${[...hash].map((byte) => byte.toString(16).padStart(2, "0")).join("")}`;
  if (actual !== digest) throw new Error(`The ${what} does not match its digest, so it was not loaded`);
}

async function body(response) {
  const chunks = [];
  let size = 0;
  for (const reader = response.body.getReader(); ; ) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > MAX_BYTES) {
      reader.cancel();
      throw new Error("It is larger than 16 MB");
    }
    chunks.push(value);
  }
  return new Uint8Array(await new Blob(chunks).arrayBuffer());
}

async function fromMirror({ registry, repository, tag, digest }, base) {
  const response = await fetch(new URL("oci/index.json", base));
  if (!response.ok) return null;
  const { components } = await response.json();
  const entry = components.find(
    (item) => item.name === `${registry}/${repository}` && (digest ? item.digest === digest : item.tag === tag),
  );
  if (!entry) return null;
  const file = await fetch(new URL(`oci/${entry.file}`, base));
  if (!file.ok) throw new Error(`This site's copy could not be read: the server answered ${file.status}`);
  const bytes = await body(file);
  await verify(bytes, entry.layer, "component");
  return bytes;
}

async function fromRegistry({ registry, repository, tag, digest }) {
  let token = null;
  const get = async (path, accept) => {
    const request = () =>
      fetch(`https://${registry}/v2/${repository}/${path}`, {
        headers: { ...(accept && { accept }), ...(token && { authorization: `Bearer ${token}` }) },
        credentials: "omit",
      });
    let response;
    try {
      response = await request();
      if (response.status === 401 && !token) {
        token = await authorize(response.headers.get("www-authenticate"), repository);
        response = await request();
      }
    } catch (error) {
      // Browsers do not say why. Nearly always, it is this.
      if (error instanceof TypeError) {
        throw new Error(`${registry} does not let web pages download from it, or it cannot be reached. Download the component yourself, then drop the file on the stage.`);
      }
      throw error;
    }
    if (response.status === 401 || response.status === 403) throw new Error(`${registry} does not allow anonymous access to ${repository}`);
    if (response.status === 404) throw new Error(`${registry} does not have it`);
    if (!response.ok) throw new Error(`${registry} answered ${response.status}`);
    return body(response);
  };
  const manifestAt = async (wanted) => {
    const bytes = await get(`manifests/${wanted}`, MANIFEST_TYPES.join(", "));
    if (wanted.startsWith("sha256:")) await verify(bytes, wanted, "manifest");
    return JSON.parse(new TextDecoder().decode(bytes));
  };

  let manifest = await manifestAt(digest ?? tag);
  if (manifest.manifests) {
    const wasm = manifest.manifests.find(({ platform }) => platform?.architecture === "wasm") ?? manifest.manifests[0];
    if (!wasm) throw new Error("It is an empty index");
    manifest = await manifestAt(wasm.digest);
  }
  const layer = manifest.layers?.find(({ mediaType }) => WASM_TYPES.includes(mediaType));
  if (!layer) throw new Error("It is not a WebAssembly component");
  if (layer.size > MAX_BYTES) throw new Error("It is larger than 16 MB");
  const bytes = await get(`blobs/${layer.digest}`);
  await verify(bytes, layer.digest, "component");
  return bytes;
}

// Follows `Bearer realm="…",service="…"` to a token for anonymous reading.
async function authorize(header, repository) {
  const fields = Object.fromEntries([...(header ?? "").matchAll(/(\w+)="([^"]*)"/g)].map(([, key, value]) => [key, value]));
  if (!/^bearer /i.test(header ?? "") || !fields.realm?.startsWith("https://")) return null;
  const url = new URL(fields.realm);
  if (fields.service) url.searchParams.set("service", fields.service);
  url.searchParams.set("scope", `repository:${repository}:pull`);
  const response = await fetch(url, { credentials: "omit" });
  if (!response.ok) return null;
  const { token, access_token } = await response.json();
  return token ?? access_token ?? null;
}

// Resolves to the component's bytes. `base` is the address of this site.
export async function pull(text, base) {
  const reference = parseReference(text);
  return (await fromMirror(reference, base)) ?? fromRegistry(reference);
}
