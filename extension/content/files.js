// Which files a chat gets are read, and how. Text is checked; images, PDF and archives are not.
globalThis.safePaste ??= {};

safePaste.files = (() => {
  const LARGEST = 4 * 1024 * 1024;
  const BINARY = /\.(?:png|jpe?g|gif|webp|heic|avif|bmp|tiff?|ico|pdf|docx?|xlsx?|pptx?|od[tsp]|zip|gz|tgz|bz2|xz|7z|rar|mp[34]|m4a|wav|ogg|webm|mov|mkv|woff2?|ttf|otf|exe|dll|dmg|iso|so|dylib|class|jar|wasm|sqlite|db)$/i;

  const decode = (bytes) => {
    const starts = (...mark) => mark.every((byte, index) => bytes[index] === byte);
    if (starts(0xff, 0xfe)) return new TextDecoder("utf-16le").decode(bytes);
    if (starts(0xfe, 0xff)) return new TextDecoder("utf-16be").decode(bytes);
    try {
      return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
    } catch {
      return new TextDecoder("windows-1252").decode(bytes);
    }
  };

  /**
   * @returns `{kind: "text", text}`, `{kind: "image"}`, `{kind: "binary"}` or `{kind: "large"}`
   */
  const read = async (file) => {
    if (file.type.startsWith("image/") && file.type !== "image/svg+xml") return { kind: "image" };
    const start = new Uint8Array(await file.slice(0, 8192).arrayBuffer());
    const isWide = (start[0] === 0xff && start[1] === 0xfe) || (start[0] === 0xfe && start[1] === 0xff);
    if (!isWide && start.includes(0)) return { kind: "binary" };
    // A name says little: `secrets.pdf` that holds plain text is text. Only what also looks binary
    // is left alone.
    if (BINARY.test(file.name)) {
      const strange = start.filter((byte) => byte < 9 || (byte > 13 && byte < 32) || byte > 126).length;
      if (strange > start.length / 50 || start[0] === 0x25) return { kind: "binary" };
    }
    if (file.size > LARGEST) return { kind: "large" };
    return { kind: "text", text: decode(new Uint8Array(await file.arrayBuffer())) };
  };

  const copy = (file, text) =>
    new File([text], file.name, { type: file.type, lastModified: file.lastModified });

  return { read, copy };
})();
