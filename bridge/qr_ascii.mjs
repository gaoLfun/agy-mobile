/**
 * 纯 JavaScript 零依赖 QR Code（Byte 模式 / ECC Level L）编码与终端渲染模块。
 *
 * 职责：
 * 1) 支持 QR Version 1~14（最高 458 UTF-8 字节），完整实现 GF(256) Reed-Solomon 纠错、
 *    BCH 格式/版本信息编码与 8 种掩码惩罚择优；
 * 2) 使用 Unicode 上下半块字符（█、▀、▄、空格）在终端渲染高对比度紧凑二维码。
 */

// ECC Level L（纠错等级 01）各版本参数：[总码字, 每块纠错码字, G1块数, G1数据码字, G2块数, G2数据码字, 对齐图案坐标]
const VERSION_SPECS = [
  null,
  [26, 7, 1, 19, 0, 0, []],
  [44, 10, 1, 34, 0, 0, [6, 18]],
  [70, 15, 1, 55, 0, 0, [6, 22]],
  [100, 20, 1, 80, 0, 0, [6, 26]],
  [134, 26, 1, 108, 0, 0, [6, 30]],
  [172, 18, 2, 68, 0, 0, [6, 34]],
  [196, 20, 2, 78, 0, 0, [6, 22, 38]],
  [242, 24, 2, 97, 0, 0, [6, 24, 42]],
  [292, 30, 2, 116, 0, 0, [6, 26, 46]],
  [346, 18, 2, 68, 2, 69, [6, 28, 50]],
  [404, 20, 4, 81, 0, 0, [6, 30, 54]],
  [466, 24, 2, 92, 2, 93, [6, 32, 58]],
  [532, 26, 4, 107, 0, 0, [6, 34, 62]],
  [581, 30, 3, 115, 1, 116, [6, 26, 46, 66]],
];

const GF_EXP = new Uint8Array(512);
const GF_LOG = new Uint8Array(256);
(() => {
  let val = 1;
  for (let i = 0; i < 255; i += 1) {
    GF_EXP[i] = val;
    GF_LOG[val] = i;
    val <<= 1;
    if (val & 0x100) val ^= 0x11d;
  }
  for (let i = 255; i < 512; i += 1) {
    GF_EXP[i] = GF_EXP[i - 255];
  }
})();

function gfMul(a, b) {
  if (a === 0 || b === 0) return 0;
  return GF_EXP[GF_LOG[a] + GF_LOG[b]];
}

function buildRsGenerator(degree) {
  let poly = new Uint8Array([1]);
  for (let i = 0; i < degree; i += 1) {
    const next = new Uint8Array(poly.length + 1);
    const root = GF_EXP[i];
    for (let j = 0; j < poly.length; j += 1) {
      next[j] ^= poly[j];
      next[j + 1] ^= gfMul(poly[j], root);
    }
    poly = next;
  }
  return poly;
}

function computeRsRemainder(data, ecCount) {
  const gen = buildRsGenerator(ecCount);
  const work = new Uint8Array(data.length + ecCount);
  work.set(data, 0);
  for (let i = 0; i < data.length; i += 1) {
    const coef = work[i];
    if (coef === 0) continue;
    for (let j = 1; j < gen.length; j += 1) {
      work[i + j] ^= gfMul(gen[j], coef);
    }
  }
  return work.slice(data.length);
}

function selectVersion(byteLength) {
  for (let v = 1; v < VERSION_SPECS.length; v += 1) {
    const [, , g1Count, g1Data, g2Count, g2Data] = VERSION_SPECS[v];
    const totalData = g1Count * g1Data + g2Count * g2Data;
    const countBits = v <= 9 ? 8 : 16;
    const neededBits = 4 + countBits + byteLength * 8;
    if (neededBits <= totalData * 8) {
      return v;
    }
  }
  throw new Error(`输入内容过长（${byteLength} 字节），超出当前支持的最大 QR 容量`);
}

function buildCodewords(bytes, version) {
  const [, ecPerBlock, g1Count, g1Data, g2Count, g2Data] = VERSION_SPECS[version];
  const totalData = g1Count * g1Data + g2Count * g2Data;
  const countBits = version <= 9 ? 8 : 16;

  const bits = [];
  const pushBits = (val, len) => {
    for (let i = len - 1; i >= 0; i -= 1) {
      bits.push((val >>> i) & 1);
    }
  };

  pushBits(0b0100, 4); // Byte 模式指示符
  pushBits(bytes.length, countBits);
  for (const b of bytes) {
    pushBits(b, 8);
  }

  const maxBits = totalData * 8;
  const termBits = Math.min(4, maxBits - bits.length);
  for (let i = 0; i < termBits; i += 1) bits.push(0);
  while (bits.length % 8 !== 0) bits.push(0);

  const dataBytes = new Uint8Array(totalData);
  let byteIdx = 0;
  for (let i = 0; i < bits.length; i += 8) {
    let val = 0;
    for (let j = 0; j < 8; j += 1) {
      val = (val << 1) | bits[i + j];
    }
    dataBytes[byteIdx++] = val;
  }

  const padBytes = [0xec, 0x11];
  let padIdx = 0;
  while (byteIdx < totalData) {
    dataBytes[byteIdx++] = padBytes[padIdx % 2];
    padIdx += 1;
  }

  const dataBlocks = [];
  const ecBlocks = [];
  let offset = 0;
  for (let i = 0; i < g1Count; i += 1) {
    const blk = dataBytes.slice(offset, offset + g1Data);
    offset += g1Data;
    dataBlocks.push(blk);
    ecBlocks.push(computeRsRemainder(blk, ecPerBlock));
  }
  for (let i = 0; i < g2Count; i += 1) {
    const blk = dataBytes.slice(offset, offset + g2Data);
    offset += g2Data;
    dataBlocks.push(blk);
    ecBlocks.push(computeRsRemainder(blk, ecPerBlock));
  }

  const result = [];
  const maxDataLen = Math.max(g1Data, g2Data);
  for (let col = 0; col < maxDataLen; col += 1) {
    for (const blk of dataBlocks) {
      if (col < blk.length) result.push(blk[col]);
    }
  }
  for (let col = 0; col < ecPerBlock; col += 1) {
    for (const blk of ecBlocks) {
      result.push(blk[col]);
    }
  }
  return result;
}

function createFunctionGrid(version) {
  const size = 4 * version + 17;
  const modules = Array.from({ length: size }, () => new Uint8Array(size));
  const isFunc = Array.from({ length: size }, () => new Uint8Array(size));

  const setFunc = (r, c, dark) => {
    if (r < 0 || r >= size || c < 0 || c >= size) return;
    modules[r][c] = dark ? 1 : 0;
    isFunc[r][c] = 1;
  };

  const drawFinder = (top, left) => {
    for (let dr = -1; dr <= 7; dr += 1) {
      for (let dc = -1; dc <= 7; dc += 1) {
        const r = top + dr;
        const c = left + dc;
        if (r < 0 || r >= size || c < 0 || c >= size) continue;
        const inOuter = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
        const onBorder = dr === 0 || dr === 6 || dc === 0 || dc === 6;
        const inCenter = dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4;
        setFunc(r, c, inOuter && (onBorder || inCenter));
      }
    }
  };

  drawFinder(0, 0);
  drawFinder(0, size - 7);
  drawFinder(size - 7, 0);

  const alignCenters = VERSION_SPECS[version][6];
  for (const rCenter of alignCenters) {
    for (const cCenter of alignCenters) {
      const overlapsFinder =
        (rCenter <= 8 && cCenter <= 8) ||
        (rCenter <= 8 && cCenter >= size - 8) ||
        (rCenter >= size - 8 && cCenter <= 8);
      if (overlapsFinder) continue;
      for (let dr = -2; dr <= 2; dr += 1) {
        for (let dc = -2; dc <= 2; dc += 1) {
          const isDark = Math.abs(dr) === 2 || Math.abs(dc) === 2 || (dr === 0 && dc === 0);
          setFunc(rCenter + dr, cCenter + dc, isDark);
        }
      }
    }
  }

  for (let i = 8; i < size - 8; i += 1) {
    setFunc(6, i, i % 2 === 0);
    setFunc(i, 6, i % 2 === 0);
  }

  // 固定深色模块
  setFunc(4 * version + 9, 8, true);

  // 预留格式信息区（掩码选择后再写入）
  for (let i = 0; i <= 8; i += 1) {
    if (i !== 6) {
      setFunc(8, i, false);
      setFunc(i, 8, false);
    }
  }
  for (let i = size - 8; i < size; i += 1) {
    setFunc(8, i, false);
  }
  for (let i = size - 7; i < size; i += 1) {
    setFunc(i, 8, false);
  }

  // Version >= 7 预留 18 位版本信息区
  if (version >= 7) {
    let rem = version;
    for (let i = 0; i < 12; i += 1) {
      rem = (rem << 1) ^ ((rem >>> 11) * 0x1f25);
    }
    const verBits = (version << 12) | rem;
    for (let i = 0; i < 18; i += 1) {
      const dark = ((verBits >>> i) & 1) === 1;
      const a = Math.floor(i / 3);
      const b = i % 3;
      setFunc(a, size - 11 + b, dark);
      setFunc(size - 11 + b, a, dark);
    }
  }

  return { size, modules, isFunc };
}

function placeCodewords(modules, isFunc, codewords) {
  const size = modules.length;
  let bitIndex = 0;
  const totalBits = codewords.length * 8;
  let upward = true;

  for (let rightCol = size - 1; rightCol >= 1; rightCol -= 2) {
    if (rightCol === 6) rightCol -= 1;
    for (let step = 0; step < size; step += 1) {
      const r = upward ? size - 1 - step : step;
      for (const c of [rightCol, rightCol - 1]) {
        if (isFunc[r][c]) continue;
        let dark = false;
        if (bitIndex < totalBits) {
          const cw = codewords[bitIndex >>> 3];
          dark = ((cw >>> (7 - (bitIndex & 7))) & 1) === 1;
          bitIndex += 1;
        }
        modules[r][c] = dark ? 1 : 0;
      }
    }
    upward = !upward;
  }
}

function shouldMask(maskId, r, c) {
  switch (maskId) {
    case 0:
      return (r + c) % 2 === 0;
    case 1:
      return r % 2 === 0;
    case 2:
      return c % 3 === 0;
    case 3:
      return (r + c) % 3 === 0;
    case 4:
      return (Math.floor(r / 2) + Math.floor(c / 3)) % 2 === 0;
    case 5:
      return ((r * c) % 2) + ((r * c) % 3) === 0;
    case 6:
      return (((r * c) % 2) + ((r * c) % 3)) % 2 === 0;
    case 7:
      return (((r + c) % 2) + ((r * c) % 3)) % 2 === 0;
    default:
      return false;
  }
}

function writeFormatInfo(modules, maskId) {
  const size = modules.length;
  // ECC L 对应 0b01
  const data = (0b01 << 3) | maskId;
  let rem = data;
  for (let i = 0; i < 10; i += 1) {
    rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
  }
  const formatBits = ((data << 10) | rem) ^ 0x5412;

  for (let i = 0; i <= 5; i += 1) {
    modules[8][i] = (formatBits >>> i) & 1;
  }
  modules[8][7] = (formatBits >>> 6) & 1;
  modules[8][8] = (formatBits >>> 7) & 1;
  modules[7][8] = (formatBits >>> 8) & 1;
  for (let i = 9; i < 15; i += 1) {
    modules[14 - i][8] = (formatBits >>> i) & 1;
  }

  for (let i = 0; i < 8; i += 1) {
    modules[8][size - 1 - i] = (formatBits >>> i) & 1;
  }
  for (let i = 8; i < 15; i += 1) {
    modules[size - 15 + i][8] = (formatBits >>> i) & 1;
  }
}

function computePenalty(modules) {
  const size = modules.length;
  let penalty = 0;

  // 规则 1：同色连续 >= 5
  for (let r = 0; r < size; r += 1) {
    let runColor = modules[r][0];
    let runLen = 1;
    for (let c = 1; c < size; c += 1) {
      if (modules[r][c] === runColor) {
        runLen += 1;
      } else {
        if (runLen >= 5) penalty += 3 + (runLen - 5);
        runColor = modules[r][c];
        runLen = 1;
      }
    }
    if (runLen >= 5) penalty += 3 + (runLen - 5);
  }
  for (let c = 0; c < size; c += 1) {
    let runColor = modules[0][c];
    let runLen = 1;
    for (let r = 1; r < size; r += 1) {
      if (modules[r][c] === runColor) {
        runLen += 1;
      } else {
        if (runLen >= 5) penalty += 3 + (runLen - 5);
        runColor = modules[r][c];
        runLen = 1;
      }
    }
    if (runLen >= 5) penalty += 3 + (runLen - 5);
  }

  // 规则 2：2x2 同色块
  for (let r = 0; r < size - 1; r += 1) {
    for (let c = 0; c < size - 1; c += 1) {
      const v = modules[r][c];
      if (modules[r][c + 1] === v && modules[r + 1][c] === v && modules[r + 1][c + 1] === v) {
        penalty += 3;
      }
    }
  }

  // 规则 3：类定位图案 1011101 + 4 浅色
  const hasFinderPattern = (getVal, len) => {
    let hits = 0;
    for (let i = 0; i <= len - 11; i += 1) {
      const p1 =
        getVal(i) === 1 &&
        getVal(i + 1) === 0 &&
        getVal(i + 2) === 1 &&
        getVal(i + 3) === 1 &&
        getVal(i + 4) === 1 &&
        getVal(i + 5) === 0 &&
        getVal(i + 6) === 1 &&
        getVal(i + 7) === 0 &&
        getVal(i + 8) === 0 &&
        getVal(i + 9) === 0 &&
        getVal(i + 10) === 0;
      const p2 =
        getVal(i) === 0 &&
        getVal(i + 1) === 0 &&
        getVal(i + 2) === 0 &&
        getVal(i + 3) === 0 &&
        getVal(i + 4) === 1 &&
        getVal(i + 5) === 0 &&
        getVal(i + 6) === 1 &&
        getVal(i + 7) === 1 &&
        getVal(i + 8) === 1 &&
        getVal(i + 9) === 0 &&
        getVal(i + 10) === 1;
      if (p1 || p2) hits += 1;
    }
    return hits * 40;
  };
  for (let r = 0; r < size; r += 1) {
    penalty += hasFinderPattern((i) => modules[r][i], size);
  }
  for (let c = 0; c < size; c += 1) {
    penalty += hasFinderPattern((i) => modules[i][c], size);
  }

  // 规则 4：深色占比偏离 50%
  let darkCount = 0;
  for (let r = 0; r < size; r += 1) {
    for (let c = 0; c < size; c += 1) {
      if (modules[r][c] === 1) darkCount += 1;
    }
  }
  const pct = (darkCount * 100) / (size * size);
  const k = Math.floor(Math.abs(pct - 50) / 5);
  penalty += k * 10;
  return penalty;
}

/**
 * 将字符串编码为 QR Code 二值矩阵（ECC Level L，Byte 模式）。
 */
export function encodeQrMatrix(text) {
  const str = String(text ?? '');
  const bytes = Buffer.from(str, 'utf8');
  const version = selectVersion(bytes.length);
  const codewords = buildCodewords(bytes, version);
  const { size, modules: baseModules, isFunc } = createFunctionGrid(version);
  placeCodewords(baseModules, isFunc, codewords);

  let bestPenalty = Infinity;
  let bestModules = null;
  let bestMask = 0;

  for (let maskId = 0; maskId < 8; maskId += 1) {
    const candidate = baseModules.map((row) => new Uint8Array(row));
    for (let r = 0; r < size; r += 1) {
      for (let c = 0; c < size; c += 1) {
        if (!isFunc[r][c] && shouldMask(maskId, r, c)) {
          candidate[r][c] ^= 1;
        }
      }
    }
    writeFormatInfo(candidate, maskId);
    const penalty = computePenalty(candidate);
    if (penalty < bestPenalty) {
      bestPenalty = penalty;
      bestModules = candidate;
      bestMask = maskId;
    }
  }

  return {
    version,
    size,
    mask: bestMask,
    modules: bestModules.map((row) => Array.from(row)),
  };
}

/**
 * 使用 Unicode 上下半块字符将 QR 矩阵或文本渲染为适合终端展示的字符串。
 * 默认按深色终端背景配色（浅色静区使用 █，深色模块使用空格）。
 */
export function renderQrAscii(textOrMatrix, { quietZone = 2, invert = false } = {}) {
  const matrix =
    typeof textOrMatrix === 'string'
      ? encodeQrMatrix(textOrMatrix)
      : textOrMatrix;
  if (!matrix || !Array.isArray(matrix.modules) || matrix.modules.length === 0) {
    throw new Error('无效的 QR 矩阵');
  }
  const mods = matrix.modules;
  const size = mods.length;
  const margin = Math.max(0, Math.floor(quietZone));
  const fullSize = size + margin * 2;

  const isDarkAt = (r, c) => {
    const mr = r - margin;
    const mc = c - margin;
    if (mr < 0 || mr >= size || mc < 0 || mc >= size) {
      return false;
    }
    return mods[mr][mc] === 1;
  };

  const lines = [];
  for (let r = 0; r < fullSize; r += 2) {
    let line = '';
    for (let c = 0; c < fullSize; c += 1) {
      const topDark = isDarkAt(r, c);
      const bottomDark = r + 1 < fullSize ? isDarkAt(r + 1, c) : false;
      const topFg = invert ? topDark : !topDark;
      const bottomFg = invert ? bottomDark : !bottomDark;

      if (topFg && bottomFg) {
        line += '█';
      } else if (topFg && !bottomFg) {
        line += '▀';
      } else if (!topFg && bottomFg) {
        line += '▄';
      } else {
        line += ' ';
      }
    }
    lines.push(line);
  }
  return lines.join('\n');
}
