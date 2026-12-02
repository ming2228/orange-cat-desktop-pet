// Repackage the existing PNG representations without resampling or changing artwork.
import { readFile, writeFile } from 'node:fs/promises';
const source = await readFile(new URL('../assets/CatKeyboard.icns', import.meta.url));
const representations = new Map();
for (let offset = 8; offset + 8 <= source.length;) {
  const size = source.readUInt32BE(offset + 4);
  if (size < 8 || offset + size > source.length) throw new Error('Invalid ICNS block');
  const data = source.subarray(offset + 8, offset + size);
  if (data.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex'))) {
    const width = data.readUInt32BE(16);
    if (width <= 256 && !representations.has(width)) representations.set(width, data);
  }
  offset += size;
}
const images = [...representations].sort((a, b) => a[0] - b[0]);
const directory = Buffer.alloc(6 + images.length * 16);
directory.writeUInt16LE(1, 2);
directory.writeUInt16LE(images.length, 4);
let offset = directory.length;
for (const [index, [width, data]] of images.entries()) {
  const entry = 6 + index * 16;
  directory[entry] = directory[entry + 1] = width === 256 ? 0 : width;
  directory.writeUInt16LE(1, entry + 4);
  directory.writeUInt16LE(32, entry + 6);
  directory.writeUInt32LE(data.length, entry + 8);
  directory.writeUInt32LE(offset, entry + 12);
  offset += data.length;
}
await writeFile(new URL('app.ico', import.meta.url), Buffer.concat([directory, ...images.map(([, data]) => data)]));
