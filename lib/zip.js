/**
 * 零依赖 STORE 模式 ZIP 打包器
 * 移植自 ltaoo/wx_channels_download (internal/workers/sph/worker.js)
 */

const crcTable = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i += 1) {
    let c = i;
    for (let k = 0; k < 8; k += 1) {
      c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[i] = c >>> 0;
  }
  return table;
})();

export function crc32(data) {
  const bytes = data instanceof Uint8Array ? data : new Uint8Array(data);
  let crc = 0xffffffff;
  for (let i = 0; i < bytes.length; i += 1) {
    crc = crcTable[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function writeZipHeader(
  view,
  signature,
  version,
  flags,
  method,
  time,
  date,
  crc,
  compressedSize,
  size,
  nameLength,
  extraLength,
  offset = 0
) {
  if (signature) view.setUint32(offset, signature, true);
  view.setUint16(offset + 4, version, true);
  view.setUint16(offset + 6, flags, true);
  view.setUint16(offset + 8, method, true);
  view.setUint16(offset + 10, time, true);
  view.setUint16(offset + 12, date, true);
  view.setUint32(offset + 14, crc, true);
  view.setUint32(offset + 18, compressedSize, true);
  view.setUint32(offset + 22, size, true);
  view.setUint16(offset + 26, nameLength, true);
  view.setUint16(offset + 28, extraLength, true);
}

function concatUint8Arrays(parts) {
  const size = parts.reduce((sum, part) => sum + part.length, 0);
  const out = new Uint8Array(size);
  let offset = 0;
  for (const part of parts) {
    out.set(part, offset);
    offset += part.length;
  }
  return out;
}

/**
 * 将条目数组打包为标准 UTF-8 文件名 ZIP 字节流
 * @param {Array<{ name: string, data: Uint8Array|ArrayBuffer }>} entries
 * @returns {Uint8Array}
 */
export function buildZip(entries) {
  const encoder = new TextEncoder();
  const chunks = [];
  const central = [];
  let offset = 0;

  const now = new Date();
  const dosTime =
    (now.getHours() << 11) | (now.getMinutes() << 5) | Math.floor(now.getSeconds() / 2);
  const dosDate =
    ((now.getFullYear() - 1980) << 9) | ((now.getMonth() + 1) << 5) | now.getDate();

  // UTF-8 filename flag (bit 11 = 0x0800) ensures proper Chinese filenames in unzip tools
  const utf8Flag = 0x0800;

  for (const entry of entries) {
    const nameBytes = encoder.encode(entry.name);
    const data = entry.data instanceof Uint8Array ? entry.data : new Uint8Array(entry.data);
    const crc = crc32(data);

    const local = new Uint8Array(30 + nameBytes.length);
    const localView = new DataView(local.buffer);
    writeZipHeader(
      localView,
      0x04034b50,
      20,
      utf8Flag,
      0,
      dosTime,
      dosDate,
      crc,
      data.length,
      data.length,
      nameBytes.length,
      0
    );
    local.set(nameBytes, 30);
    chunks.push(local, data);

    const centralHeader = new Uint8Array(46 + nameBytes.length);
    const centralView = new DataView(centralHeader.buffer);
    centralView.setUint32(0, 0x02014b50, true);
    centralView.setUint16(4, 20, true);
    centralView.setUint16(6, 20, true);
    centralView.setUint16(8, utf8Flag, true);
    centralView.setUint16(10, 0, true);
    centralView.setUint16(12, dosTime, true);
    centralView.setUint16(14, dosDate, true);
    centralView.setUint32(16, crc, true);
    centralView.setUint32(20, data.length, true);
    centralView.setUint32(24, data.length, true);
    centralView.setUint16(28, nameBytes.length, true);
    centralView.setUint16(30, 0, true);
    centralView.setUint16(32, 0, true);
    centralView.setUint16(34, 0, true);
    centralView.setUint16(36, 0, true);
    centralView.setUint32(38, 0, true);
    centralView.setUint32(42, offset, true);
    centralHeader.set(nameBytes, 46);
    central.push(centralHeader);

    offset += local.length + data.length;
  }

  const centralSize = central.reduce((sum, item) => sum + item.length, 0);
  const end = new Uint8Array(22);
  const endView = new DataView(end.buffer);
  endView.setUint32(0, 0x06054b50, true);
  endView.setUint16(8, entries.length, true);
  endView.setUint16(10, entries.length, true);
  endView.setUint32(12, centralSize, true);
  endView.setUint32(16, offset, true);

  return concatUint8Arrays([...chunks, ...central, end]);
}
