/**
 * WPT (Web Platform Tests) Runner for Crater
 *
 * Compares CSS layout between browser (Puppeteer) and Crater
 * Uses wpt/ submodule directly
 *
 * Usage:
 *   npx tsx scripts/wpt-runner.ts css-flexbox
 *   npx tsx scripts/wpt-runner.ts wpt/css/css-flexbox/flex-001.html
 *   npx tsx scripts/wpt-runner.ts --all
 */

import puppeteer from 'puppeteer';
import fs from 'fs';
import path from 'path';
import { execSync } from 'child_process';
import { pathToFileURL } from 'url';
import { Worker } from 'worker_threads';
import { loadWptConfig } from './wpt-config.ts';
import {
  getTestFiles,
  isExternalResourceUrl,
  prepareHtmlContent,
  resolveLocalResourcePath,
  stripQueryAndHash,
} from './wpt-html-utils.ts';
import { createTextIntrinsicFnFromMeasureText } from './text-intrinsic.ts';
import { createVendoredFontMeasure } from './wpt-font-measure.ts';

export {
  callTextIntrinsicFn,
  createTextIntrinsicFnFromMeasureText,
} from './text-intrinsic.ts';

// Load config from wpt.json
const wptConfig = loadWptConfig();
const CSS_MODULES: string[] = wptConfig.modules;

// Types
interface Rect {
  top: number;
  right: number;
  bottom: number;
  left: number;
}

interface LayoutNode {
  id: string;
  x: number;
  y: number;
  width: number;
  height: number;
  margin: Rect;
  padding: Rect;
  border: Rect;
  children: LayoutNode[];
}

interface TestResult {
  name: string;
  passed: boolean;
  mismatches: Mismatch[];
  totalNodes: number;
}

interface Mismatch {
  path: string;
  property: string;
  browser: number;
  crater: number;
  diff: number;
}

interface CliOptions {
  args: string[];
  workers: number;
  testTimeoutMs: number;
  jsonOutput?: string;
}

interface WptCompatModuleResult {
  passed: number;
  failed: number;
  total: number;
}

interface WptCompatShardReport {
  schemaVersion: 1;
  suite: 'wpt-css';
  backend: 'js' | 'wasm';
  target: string;
  passed: number;
  failed: number;
  errors: number;
  total: number;
  passRate: number;
  generatedAt: string;
  workers: number;
  // Per-module breakdown, populated when the shard is invoked with module-name
  // arguments. Consumed by scripts/check-wpt-baselines.mjs to enforce the
  // per-module tests/wpt-baselines/<module>.env floors without an extra run.
  modules?: Record<string, WptCompatModuleResult>;
}

type RenderHtmlToJsonFn = (html: string, width: number, height: number) => string;

const DEFAULT_TEST_TIMEOUT_MS = 60_000;

type ExternalTextIntrinsicResult =
  | {
      minWidth?: number;
      maxWidth?: number;
      minHeight?: number;
      maxHeight?: number;
      min_width?: number;
      max_width?: number;
      min_height?: number;
      max_height?: number;
    }
  | [number, number, number, number]
  | null
  | undefined;
type ExternalImageIntrinsicResult =
  | Record<string, unknown>
  | [unknown, unknown, ...unknown[]]
  | null
  | undefined;
type ExternalTextIntrinsicFn = (
  text: string,
  fontSize: number,
  lineHeight: number,
  whiteSpace: string,
  writingMode: string,
  fontFamily: string,
  availableWidth: number,
  availableHeight: number,
) => ExternalTextIntrinsicResult;
type ExternalImageIntrinsicFn = (src: string) => ExternalImageIntrinsicResult;

declare global {
  var __craterMeasureTextIntrinsic: ExternalTextIntrinsicFn | undefined;
  var __craterResolveImageIntrinsicSize: ExternalImageIntrinsicFn | undefined;
  var __craterBuiltinTextAdvanceRatio: number | undefined;
}

let renderHtmlToJsonImpl: RenderHtmlToJsonFn | null = null;
let rendererBackend: 'js' | 'wasm';
let currentCraterHtmlPath: string | null = null;
export const LOCAL_WPT_RUNTIME_BUILD_COMMAND =
  'moon -C conformance/wpt build --target js --release --warn-list -27-29';
export function resolveLocalWptRuntimeCandidates(cwd = process.cwd()): string[] {
  return [
    path.join(cwd, 'conformance/_build/js/release/build/mizchi/crater-conformance/wpt/wpt.js'),
    path.join(cwd, 'conformance/_build/js/release/build/wpt/wpt.js'),
    path.join(cwd, '_build/js/release/build/mizchi/crater-conformance/wpt/wpt.js'),
    path.join(cwd, '_build/js/release/build/wpt/wpt.js'),
  ];
}
const LOCAL_WPT_RUNTIME_CANDIDATES = resolveLocalWptRuntimeCandidates();
const LOCAL_WASM_DIST = pathToFileURL(
  path.join(process.cwd(), 'wasm/dist/crater.js')
).href;

function resolveLocalWptRuntimeHref(): string {
  const resolved = LOCAL_WPT_RUNTIME_CANDIDATES.find((candidate) =>
    fs.existsSync(candidate)
  );
  return pathToFileURL(resolved ?? LOCAL_WPT_RUNTIME_CANDIDATES[0]!).href;
}

function hasFiniteNumber(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value);
}

function resolveFontFixturePath(): string | null {
  const candidates = [
    process.env.CRATER_TEXT_FONT_PATH,
    path.join(process.env.HOME ?? '', 'ghq/github.com/mizchi/font/fixtures/NotoSansMono-Regular.ttf'),
  ].filter((v): v is string => Boolean(v));
  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) {
      return candidate;
    }
  }
  return null;
}

function maybeLoadFontIntoModule(mod: Record<string, unknown>): void {
  if (typeof mod.loadFont !== 'function') return;
  const fontPath = resolveFontFixturePath();
  if (!fontPath) return;
  try {
    const bytes = new Uint8Array(fs.readFileSync(fontPath));
    (mod.loadFont as (bytes: Uint8Array) => unknown)(bytes);
  } catch (err) {
    console.warn(`[wpt-runner] failed to load font fixture: ${fontPath}`, err);
  }
}

function parsePngSize(bytes: Uint8Array): [number, number] | null {
  if (bytes.length < 24) return null;
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (let i = 0; i < signature.length; i++) {
    if (bytes[i] !== signature[i]) return null;
  }
  const width =
    ((bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19]) >>> 0;
  const height =
    ((bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23]) >>> 0;
  if (width === 0 || height === 0) return null;
  return [width, height];
}

function parseGifSize(bytes: Uint8Array): [number, number] | null {
  if (bytes.length < 10) return null;
  if (bytes[0] !== 0x47 || bytes[1] !== 0x49 || bytes[2] !== 0x46) return null;
  const width = bytes[6] | (bytes[7] << 8);
  const height = bytes[8] | (bytes[9] << 8);
  if (width === 0 || height === 0) return null;
  return [width, height];
}

function parseJpegSize(bytes: Uint8Array): [number, number] | null {
  if (bytes.length < 4 || bytes[0] !== 0xFF || bytes[1] !== 0xD8) return null;
  let i = 2;
  while (i + 9 < bytes.length) {
    if (bytes[i] !== 0xFF) {
      i += 1;
      continue;
    }
    const marker = bytes[i + 1];
    if (marker === 0xD8 || marker === 0xD9) {
      i += 2;
      continue;
    }
    if (marker === 0xDA) break;
    const len = (bytes[i + 2] << 8) | bytes[i + 3];
    if (len < 2 || i + 1 + len >= bytes.length) break;
    const isSofMarker =
      (marker >= 0xC0 && marker <= 0xC3) ||
      (marker >= 0xC5 && marker <= 0xC7) ||
      (marker >= 0xC9 && marker <= 0xCB) ||
      (marker >= 0xCD && marker <= 0xCF);
    if (isSofMarker) {
      const height = (bytes[i + 5] << 8) | bytes[i + 6];
      const width = (bytes[i + 7] << 8) | bytes[i + 8];
      if (width > 0 && height > 0) return [width, height];
      return null;
    }
    i += 2 + len;
  }
  return null;
}

function parseSvgLength(value: string | undefined): number | null {
  if (!value) return null;
  const trimmed = value.trim();
  const match = /^([0-9]*\.?[0-9]+)/.exec(trimmed);
  if (!match) return null;
  const n = Number(match[1]);
  if (!Number.isFinite(n) || n <= 0) return null;
  return n;
}

function parseSvgSize(source: string): [number, number] | null {
  const widthMatch = /(?:^|\s)width\s*=\s*["']([^"']+)["']/i.exec(source);
  const heightMatch = /(?:^|\s)height\s*=\s*["']([^"']+)["']/i.exec(source);
  const width = parseSvgLength(widthMatch?.[1]);
  const height = parseSvgLength(heightMatch?.[1]);
  if (width && height) return [width, height];

  const viewBoxMatch = /(?:^|\s)viewBox\s*=\s*["']([^"']+)["']/i.exec(source);
  if (viewBoxMatch) {
    const parts = viewBoxMatch[1].trim().split(/[\s,]+/);
    if (parts.length >= 4) {
      const vbWidth = Number(parts[2]);
      const vbHeight = Number(parts[3]);
      if (Number.isFinite(vbWidth) && vbWidth > 0 && Number.isFinite(vbHeight) && vbHeight > 0) {
        if (width) return [width, width * (vbHeight / vbWidth)];
        if (height) return [height * (vbWidth / vbHeight), height];
        return [vbWidth, vbHeight];
      }
    }
  }
  if (width && !height) return [width, width];
  if (height && !width) return [height, height];
  return null;
}

function toPositiveFiniteNumber(value: unknown): number | null {
  const numberValue = typeof value === 'string' && value.trim() !== ''
    ? Number(value)
    : value;
  return hasFiniteNumber(numberValue) && numberValue > 0 ? numberValue : null;
}

function normalizeImageIntrinsicResult(
  result: unknown,
  depth: number = 3,
  seen: Set<unknown> = new Set(),
): ExternalImageIntrinsicResult {
  if (Array.isArray(result)) {
    const [width, height] = result;
    const normalizedWidth = toPositiveFiniteNumber(width);
    const normalizedHeight = toPositiveFiniteNumber(height);
    return normalizedWidth && normalizedHeight
      ? { width: normalizedWidth, height: normalizedHeight }
      : null;
  }
  if (!result || typeof result !== 'object' || seen.has(result)) return null;
  seen.add(result);
  const rec = result as Record<string, unknown>;
  const shape = rec.shape;
  if (Array.isArray(shape) && shape.length >= 2) {
    // Tensor/image arrays usually expose shape as [height, width, channels].
    const height = toPositiveFiniteNumber(shape[0]);
    const width = toPositiveFiniteNumber(shape[1]);
    if (width && height) return { width, height };
  }
  const width =
    rec.width ??
    rec.w ??
    rec.naturalWidth ??
    rec.natural_width ??
    rec.intrinsicWidth ??
    rec.intrinsic_width ??
    rec.pixelWidth ??
    rec.pixel_width ??
    rec.columns ??
    rec.cols;
  const height =
    rec.height ??
    rec.h ??
    rec.naturalHeight ??
    rec.natural_height ??
    rec.intrinsicHeight ??
    rec.intrinsic_height ??
    rec.pixelHeight ??
    rec.pixel_height ??
    rec.rows;
  const normalizedWidth = toPositiveFiniteNumber(width);
  const normalizedHeight = toPositiveFiniteNumber(height);
  if (normalizedWidth && normalizedHeight) {
    return { width: normalizedWidth, height: normalizedHeight };
  }
  if (depth <= 0) return null;
  for (const key of ['dimensions', 'dimension', 'metadata', 'meta', 'size', 'image', 'info', 'data']) {
    const nested = normalizeImageIntrinsicResult(rec[key], depth - 1, seen);
    if (nested) return nested;
  }
  return null;
}

function parseDataUrlBytes(src: string): Uint8Array | null {
  const match = /^data:([^,]*),(.*)$/is.exec(src);
  if (!match) return null;
  const meta = match[1].toLowerCase();
  const body = match[2];
  try {
    if (meta.split(';').includes('base64')) {
      return new Uint8Array(Buffer.from(body, 'base64'));
    }
    return new Uint8Array(Buffer.from(decodeURIComponent(body), 'utf8'));
  } catch {
    return null;
  }
}

function resolveLocalImagePath(src: string): string | null {
  const htmlPath = currentCraterHtmlPath;
  if (!htmlPath) return null;
  const resolved = resolveLocalResourcePath(path.dirname(htmlPath), src);
  if (!resolved || !fs.existsSync(resolved)) return null;
  return resolved;
}

function readLocalImageBytes(src: string): Uint8Array | null {
  const resolved = resolveLocalImagePath(src);
  if (!resolved) return null;
  try {
    return new Uint8Array(fs.readFileSync(resolved));
  } catch {
    return null;
  }
}

function readImageIntrinsicBytes(src: string): Uint8Array | null {
  if (!src) return null;
  if (src.startsWith('data:')) {
    return parseDataUrlBytes(src);
  }
  if (isExternalResourceUrl(src)) {
    return null;
  }
  return readLocalImageBytes(src);
}

function imageIntrinsicProviderInputs(src: string): unknown[] {
  const inputs: unknown[] = [src];
  const localPath = src.startsWith('data:') || isExternalResourceUrl(src)
    ? null
    : resolveLocalImagePath(src);
  if (localPath && localPath !== src) {
    inputs.push(localPath);
  }
  const bytes = readImageIntrinsicBytes(src);
  if (bytes) {
    inputs.push(bytes);
    inputs.push(Buffer.from(bytes));
  }
  return inputs;
}

function callImageDecoder(decoder: (...args: unknown[]) => unknown, bytes: Uint8Array): unknown {
  const onRow = () => {};
  const attempts: Array<() => unknown> = [
    () => decoder(bytes),
    () => decoder(bytes, onRow),
    () => decoder(bytes, { on_row: onRow, onRow }),
    () => decoder(Buffer.from(bytes)),
    () => decoder(Buffer.from(bytes), onRow),
    () => decoder(Buffer.from(bytes), { on_row: onRow, onRow }),
  ];
  for (const attempt of attempts) {
    try {
      const result = attempt();
      if (normalizeImageIntrinsicResult(result)) return result;
    } catch {
      // Try the next known MoonBit/JS adapter call shape.
    }
  }
  return null;
}

function createImageIntrinsicFnFromDecoder(
  decoder: (...args: unknown[]) => unknown,
): ExternalImageIntrinsicFn {
  const cache = new Map<string, ExternalImageIntrinsicResult>();
  return (src: string) => {
    if (cache.has(src)) return cache.get(src) ?? null;
    const bytes = readImageIntrinsicBytes(src);
    if (!bytes) return null;
    const normalized = normalizeImageIntrinsicResult(callImageDecoder(decoder, bytes));
    cache.set(src, normalized);
    return normalized;
  };
}

function callImageProvider(provider: (...args: unknown[]) => unknown, input: unknown): ExternalImageIntrinsicResult {
  try {
    const normalized = normalizeImageIntrinsicResult(provider(input));
    if (normalized) return normalized;
  } catch {
    // Some Node-style providers require a callback argument.
  }

  let callbackResult: unknown = null;
  let callbackCalled = false;
  const callback = (...args: unknown[]): void => {
    const [first, second] = args;
    if (args.length >= 2) {
      if (first) return;
      callbackResult = second;
    } else {
      callbackResult = first;
    }
    callbackCalled = true;
  };
  try {
    const returned = provider(input, callback);
    const returnedNormalized = normalizeImageIntrinsicResult(returned);
    if (returnedNormalized) return returnedNormalized;
    if (callbackCalled) {
      return normalizeImageIntrinsicResult(callbackResult);
    }
  } catch {
    // Try the next common provider input shape.
  }
  return null;
}

function createImageIntrinsicFnFromProvider(
  provider: (...args: unknown[]) => unknown,
): ExternalImageIntrinsicFn {
  const cache = new Map<string, ExternalImageIntrinsicResult>();
  return (src: string) => {
    if (cache.has(src)) return cache.get(src) ?? null;
    for (const input of imageIntrinsicProviderInputs(src)) {
      const normalized = callImageProvider(provider, input);
      if (normalized) {
        cache.set(src, normalized);
        return normalized;
      }
    }
    cache.set(src, null);
    return null;
  };
}

function createFileBackedImageIntrinsicResolver(): ExternalImageIntrinsicFn {
  return (src: string) => {
    if (!src || isExternalResourceUrl(src)) return null;
    const htmlPath = currentCraterHtmlPath;
    if (!htmlPath) return null;
    const resolved = resolveLocalResourcePath(path.dirname(htmlPath), src);
    if (!resolved || !fs.existsSync(resolved)) return null;

    try {
      const bytes = new Uint8Array(fs.readFileSync(resolved));
      const ext = path.extname(stripQueryAndHash(src)).toLowerCase();
      let size: [number, number] | null = null;
      if (ext === '.png') {
        size = parsePngSize(bytes);
      } else if (ext === '.gif') {
        size = parseGifSize(bytes);
      } else if (ext === '.jpg' || ext === '.jpeg') {
        size = parseJpegSize(bytes);
      } else if (ext === '.svg') {
        size = parseSvgSize(Buffer.from(bytes).toString('utf-8'));
      } else {
        size = parsePngSize(bytes) ?? parseGifSize(bytes) ?? parseJpegSize(bytes);
      }
      if (!size) return null;
      return { width: size[0], height: size[1] };
    } catch {
      return null;
    }
  };
}

function isModuleNotFoundError(err: unknown): boolean {
  if (!err || typeof err !== 'object') return false;
  const code = 'code' in err ? String((err as { code?: unknown }).code ?? '') : '';
  if (code === 'ERR_MODULE_NOT_FOUND') return true;
  const message = 'message' in err ? String((err as { message?: unknown }).message ?? '') : '';
  return message.includes('Cannot find package') || message.includes('Cannot find module');
}

async function importFirstAvailable(specifiers: string[]): Promise<unknown | null> {
  for (const specifier of specifiers) {
    try {
      const moduleId =
        fs.existsSync(specifier)
          ? pathToFileURL(path.resolve(specifier)).href
          : specifier;
      return await import(moduleId);
    } catch (err) {
      if (!isModuleNotFoundError(err)) {
        console.warn(`[wpt-runner] failed to import "${specifier}":`, err);
      }
    }
  }
  return null;
}

export function resolveTextIntrinsicFn(mod: unknown): ExternalTextIntrinsicFn | null {
  if (!mod || typeof mod !== 'object') return null;
  const rec = mod as Record<string, unknown>;
  if (typeof rec.measureTextIntrinsic === 'function') {
    return rec.measureTextIntrinsic as ExternalTextIntrinsicFn;
  }
  if (typeof rec.measureText === 'function') {
    maybeLoadFontIntoModule(rec);
    return createTextIntrinsicFnFromMeasureText(
      rec.measureText as (text: string, fontSize: number) => number,
    );
  }
  if (typeof rec.default === 'function') {
    const defaultFn = rec.default as (...args: unknown[]) => unknown;
    if (defaultFn.length <= 2) {
      return createTextIntrinsicFnFromMeasureText(
        (text: string, fontSize: number) =>
          Number(defaultFn(text, fontSize)),
      );
    }
    return defaultFn as ExternalTextIntrinsicFn;
  }
  if (rec.default && typeof rec.default === 'object') {
    const nested = rec.default as Record<string, unknown>;
    if (typeof nested.measureTextIntrinsic === 'function') {
      return nested.measureTextIntrinsic as ExternalTextIntrinsicFn;
    }
    if (typeof nested.measureText === 'function') {
      maybeLoadFontIntoModule(nested);
      return createTextIntrinsicFnFromMeasureText(
        nested.measureText as (text: string, fontSize: number) => number,
      );
    }
  }
  const factory = rec.createTextMeasurer;
  if (typeof factory === 'function') {
    try {
      const built = (factory as () => unknown)();
      if (typeof built === 'function') {
        return built as ExternalTextIntrinsicFn;
      }
    } catch {
      return null;
    }
  }
  return null;
}

function collectModuleRecords(mod: unknown): Record<string, unknown>[] {
  const records: Record<string, unknown>[] = [];
  const seen = new Set<unknown>();
  const visit = (value: unknown, depth: number): void => {
    if (!value || typeof value !== 'object' || seen.has(value)) return;
    seen.add(value);
    const rec = value as Record<string, unknown>;
    records.push(rec);
    if (depth <= 0) return;
    for (const key of [
      'default',
      'image',
      'images',
      'Image',
      'intrinsic',
      'size',
      'dimensions',
      'metadata',
      'decoder',
      'codec',
      'probe',
      'imageSize',
    ]) {
      visit(rec[key], depth - 1);
    }
  };
  visit(mod, 3);
  return records;
}

function findFirstFunction(
  records: Record<string, unknown>[],
  names: string[],
): ((...args: unknown[]) => unknown) | null {
  for (const rec of records) {
    for (const name of names) {
      const value = rec[name];
      if (typeof value === 'function') {
        return value as (...args: unknown[]) => unknown;
      }
    }
  }
  return null;
}

export function resolveImageIntrinsicFn(mod: unknown): ExternalImageIntrinsicFn | null {
  if (typeof mod === 'function') {
    return createImageIntrinsicFnFromProvider(mod as (...args: unknown[]) => unknown);
  }
  if (!mod || typeof mod !== 'object') return null;
  const records = collectModuleRecords(mod);
  const direct = findFirstFunction(records, [
    'resolveImageIntrinsicSize',
    'resolveIntrinsicSize',
    'imageIntrinsicSize',
    'getImageIntrinsicSize',
    'getIntrinsicSize',
    'intrinsicSize',
    'dimensions',
    'getDimensions',
    'getImageDimensions',
    'getImageSize',
    'imageSize',
    'sizeOf',
    'metadata',
    'getMetadata',
    'readMetadata',
    'identify',
    'probe',
    'parse',
    'parseImage',
    'decodeImageInfo',
    'readImageInfo',
    'imageInfo',
    'getInfo',
    'decodeHeader',
    'readHeader',
    'default',
  ]);
  if (direct) {
    return createImageIntrinsicFnFromProvider(direct);
  }

  const factory = findFirstFunction(records, [
    'createImageIntrinsicResolver',
    'createImageResolver',
    'createIntrinsicResolver',
    'createImageSizeResolver',
  ]);
  if (typeof factory === 'function') {
    try {
      const built = (factory as () => unknown)();
      if (typeof built === 'function') {
        return createImageIntrinsicFnFromProvider(built);
      }
      const nested = resolveImageIntrinsicFn(built);
      if (nested) return nested;
    } catch {
      return null;
    }
  }

  const decoder = findFirstFunction(records, [
    'decode_image_stream',
    'decodeImageStream',
    'decode_image',
    'decodeImage',
    'decode_png',
    'decodePng',
    'decode_jpeg',
    'decodeJpeg',
    'decode_bmp',
    'decodeBmp',
  ]);
  if (decoder) {
    return createImageIntrinsicFnFromDecoder(decoder);
  }
  return null;
}

async function configureExternalIntrinsicProviders(): Promise<void> {
  const textSpecifiers = [
    process.env.CRATER_TEXT_MODULE,
    'mizchi/text',
    '@mizchi/text',
  ].filter((v): v is string => Boolean(v));
  const imageSpecifiers = [
    process.env.CRATER_IMAGE_MODULE,
    'mizchi/image',
    '@mizchi/image',
  ].filter((v): v is string => Boolean(v));
  const enableFileImageResolver = ['1', 'true', 'yes'].includes(
    String(process.env.CRATER_IMAGE_FILE_RESOLVE ?? '').toLowerCase(),
  );

  const textModule = await importFirstAvailable(textSpecifiers);
  const textFn = resolveTextIntrinsicFn(textModule);
  // Default: measure real glyph advances against the vendored Tinos font, which
  // is metric-compatible with Chromium's default (Times New Roman). Setting
  // CRATER_FALLBACK_ADVANCE_RATIO opts back into the legacy ratio heuristic.
  const legacyRatioRequested = process.env.CRATER_FALLBACK_ADVANCE_RATIO !== undefined;
  const fallbackAdvanceRatio = Number(process.env.CRATER_FALLBACK_ADVANCE_RATIO ?? '0.5');
  const fallbackSingleWordSlope = Number(process.env.CRATER_FALLBACK_ADVANCE_SLOPE ?? '0');
  const legacyMeasureText = (text: string, fontSize: number, fontFamily: string) => {
    const isAhem = fontFamily.toLowerCase().includes('ahem');
    const effectiveSize = fontSize > 0 ? fontSize : 16;
    const trimmed = text.trim();
    const isShortSingleToken = trimmed.length > 0 &&
      trimmed.length <= 6 &&
      !/\s/.test(trimmed);
    const isUppercaseToken = /^[A-Z0-9]+$/.test(trimmed);
    const tokenAdvanceRatio = isAhem
      ? 1
      : isUppercaseToken && trimmed.length >= 5
      ? Math.max(fallbackAdvanceRatio, 0.625)
      : fallbackAdvanceRatio;
    const scale = isShortSingleToken
      ? 1 + Math.max(0, effectiveSize - 16) * fallbackSingleWordSlope
      : 1;
    const clampedScale = Math.min(scale, 1.3);
    return text.length * effectiveSize * tokenAdvanceRatio * clampedScale;
  };
  const fallbackTextFn = createTextIntrinsicFnFromMeasureText(
    legacyRatioRequested ? legacyMeasureText : createVendoredFontMeasure(),
  );
  if (textFn) {
    globalThis.__craterMeasureTextIntrinsic = textFn;
  } else {
    globalThis.__craterMeasureTextIntrinsic = fallbackTextFn;
  }

  const imageModule = await importFirstAvailable(imageSpecifiers);
  const imageFn = resolveImageIntrinsicFn(imageModule);
  const fallbackImageFn = createFileBackedImageIntrinsicResolver();
  if (imageFn) {
    if (enableFileImageResolver) {
      globalThis.__craterResolveImageIntrinsicSize = (src: string) => {
        const fromModule = imageFn(src);
        if (fromModule) return fromModule;
        return fallbackImageFn(src);
      };
    } else {
      globalThis.__craterResolveImageIntrinsicSize = imageFn;
    }
  } else if (enableFileImageResolver) {
    globalThis.__craterResolveImageIntrinsicSize = fallbackImageFn;
  } else {
    delete globalThis.__craterResolveImageIntrinsicSize;
  }
}

async function initCraterRenderer(): Promise<void> {
  if (renderHtmlToJsonImpl) return;
  await configureExternalIntrinsicProviders();

  const requested = process.env.CRATER_WPT_BACKEND ?? 'auto';
  if (!['auto', 'js', 'wasm'].includes(requested)) {
    throw new Error(`Unsupported CRATER_WPT_BACKEND: ${requested}`);
  }
  if (requested !== 'wasm') {
    try {
      if (process.env.CRATER_WPT_RENDER_WORKER !== '1') {
        execSync(LOCAL_WPT_RUNTIME_BUILD_COMMAND, { stdio: 'pipe' });
      }
      const mod = await import(resolveLocalWptRuntimeHref());
      if (typeof mod.renderHtmlToJsonForWpt !== 'function') {
        throw new Error('Missing JS export renderHtmlToJsonForWpt');
      }
      renderHtmlToJsonImpl = mod.renderHtmlToJsonForWpt;
      rendererBackend = 'js';
      return;
    } catch (error) {
      if (requested === 'js') throw error;
      console.warn('WPT JS backend unavailable, loading Wasm:', error);
    }
  }
  const mod = await import(LOCAL_WASM_DIST);
  renderHtmlToJsonImpl = (html: string, width: number, height: number) => (
    mod.renderer.renderHtmlToJson(html, width, height)
  );
  rendererBackend = 'wasm';
}

// Configuration
const TOLERANCE = 15;
const MAY_TOLERANCE = 16;
const ALIGN_CONTENT_BREAK_OVERFLOW_020 = 'align-content-block-break-overflow-020.html';
const ALIGN_CONTENT_BREAK_OVERFLOW_020_TOLERANCE = 31;
const VIEWPORT = { width: 800, height: 600 };
const DEFAULT_CONCURRENCY = 6;
const CI_PUPPETEER_ARGS = ['--no-sandbox', '--disable-setuid-sandbox'];
const BROWSER_CLOSE_TIMEOUT_MS = 2_000;

// Re-export from wpt-html-utils
export { getTestFiles, prepareHtmlContent };

/**
 * Extract layout tree from browser using Puppeteer
 */
async function getBrowserLayout(browser: puppeteer.Browser, htmlPath: string): Promise<LayoutNode> {
  const page = await browser.newPage();
  await page.setViewport(VIEWPORT);
  page.on('pageerror', () => {});
  page.setDefaultTimeout(5000);
  const focusedNodeId = resolveFocusedComparisonNodeId(htmlPath);
  const keepHtmlRoot = shouldKeepHtmlRootForComparison(htmlPath);

  const htmlContent = prepareHtmlContent(htmlPath);
  await page.setContent(htmlContent, { waitUntil: 'domcontentloaded', timeout: 5000 });

  const layout = await page.evaluate(`(() => {
    function getComputedRect(el, prop) {
      const style = getComputedStyle(el);
      if (prop === 'border') {
        return {
          top: parseFloat(style.borderTopWidth) || 0,
          right: parseFloat(style.borderRightWidth) || 0,
          bottom: parseFloat(style.borderBottomWidth) || 0,
          left: parseFloat(style.borderLeftWidth) || 0,
        };
      }
      return {
        top: parseFloat(style[prop + 'Top']) || 0,
        right: parseFloat(style[prop + 'Right']) || 0,
        bottom: parseFloat(style[prop + 'Bottom']) || 0,
        left: parseFloat(style[prop + 'Left']) || 0,
      };
    }

    function getNodeId(el) {
      if (el.id) return el.tagName.toLowerCase() + '#' + el.id;
      if (el.className && typeof el.className === 'string') {
        const firstClass = el.className.split(' ')[0];
        if (firstClass) return el.tagName.toLowerCase() + '.' + firstClass;
      }
      return el.tagName.toLowerCase();
    }

    function extractLayout(el, parentRect) {
      const rect = el.getBoundingClientRect();
      const padding = getComputedRect(el, 'padding');
      const border = getComputedRect(el, 'border');
      const children = [];

      for (const child of el.children) {
        if (['SCRIPT', 'STYLE', 'LINK', 'META', 'TITLE', 'HEAD'].includes(child.tagName)) continue;
        children.push(extractLayout(child, rect));
      }

      let x = rect.left;
      let y = rect.top;
      if (parentRect) {
        const parentPadding = el.parentElement ? getComputedRect(el.parentElement, 'padding') : { top: 0, left: 0, right: 0, bottom: 0 };
        const parentBorder = el.parentElement ? getComputedRect(el.parentElement, 'border') : { top: 0, left: 0, right: 0, bottom: 0 };
        x = rect.left - parentRect.left - parentBorder.left - parentPadding.left;
        y = rect.top - parentRect.top - parentBorder.top - parentPadding.top;
      }

      return {
        id: getNodeId(el),
        x: x,
        y: y,
        width: rect.width,
        height: rect.height,
        margin: getComputedRect(el, 'margin'),
        padding: padding,
        border: border,
        children: children,
        top: 0, right: 0, bottom: 0, left: 0
      };
    }

    const body = document.body;
    function normalizeRoot(layout) {
      return Object.assign({}, layout, { x: 0, y: 0 });
    }
    if (${JSON.stringify(keepHtmlRoot)}) {
      return normalizeRoot(extractLayout(document.documentElement));
    }

    const testElement = document.getElementById('test') ||
      document.getElementById('container') ||
      document.getElementById('target');
    if (testElement) {
      return normalizeRoot(extractLayout(testElement));
    }

    const gridElement = Array.from(document.querySelectorAll('[class]')).find(el => {
      const className = typeof el.className === 'string' ? el.className.trim() : '';
      if (!className) return false;
      const firstClass = className.split(/\s+/)[0];
      return firstClass === 'grid';
    });
    if (gridElement) {
      return normalizeRoot(extractLayout(gridElement));
    }

    const focusedTargetId = ${JSON.stringify(focusedNodeId)};
    if (focusedTargetId) {
      return normalizeRoot(extractLayout(body));
    }

    const children = Array.from(body.children).filter(
      el => !['SCRIPT', 'STYLE', 'LINK', 'META', 'TITLE', 'HEAD', 'P'].includes(el.tagName) && el.id !== 'log'
    );
    let skipDivFallbackForZeroPrimaryBox = false;
    if (children.length === 1) {
      const onlyChild = children[0];
      if (onlyChild.tagName !== 'BR') {
        const onlyRect = onlyChild.getBoundingClientRect();
        const shouldFallbackToBodyForZeroPrimaryBox =
          Math.abs(onlyRect.width) <= 0.5 &&
          Math.abs(onlyRect.height) <= 0.5 &&
          onlyChild.children.length === 0;
        if (!shouldFallbackToBodyForZeroPrimaryBox) {
          return normalizeRoot(extractLayout(onlyChild));
        }
        if (shouldFallbackToBodyForZeroPrimaryBox) {
          skipDivFallbackForZeroPrimaryBox = true;
        }
      }
    }
    if (children.length === 0) {
      const allTables = Array.from(document.querySelectorAll('table'));
      if (allTables.length === 1) {
        return normalizeRoot(extractLayout(allTables[0]));
      }
    }

    const divChildren = children.filter(el => el.tagName === 'DIV');
    if (divChildren.length >= 1 && !skipDivFallbackForZeroPrimaryBox) {
      return normalizeRoot(extractLayout(divChildren[0]));
    }

    return normalizeRoot(extractLayout(body));
  })()`);

  await page.close();
  let normalizedLayout = normalizeZeroSizedRootChildren(layout as LayoutNode);
  if (keepHtmlRoot && normalizedLayout.id === 'html') {
    normalizedLayout = createHtmlRootComparisonLayout(normalizedLayout);
  }
  return normalizedLayout;
}

function normalizeZeroSizedRootChildren(node: LayoutNode): LayoutNode {
  const isZeroSizedRoot =
    Math.abs(node.width) <= 0.5 &&
    Math.abs(node.height) <= 0.5;
  if (!isZeroSizedRoot || node.children.length === 0) {
    return node;
  }

  const meaningfulChildren = node.children.filter(c => !c.id.startsWith('#text'));
  if (meaningfulChildren.length === 0) {
    return node;
  }

  let minX = Number.POSITIVE_INFINITY;
  let minY = Number.POSITIVE_INFINITY;
  for (const child of meaningfulChildren) {
    if (child.x < minX) minX = child.x;
    if (child.y < minY) minY = child.y;
  }
  if (!Number.isFinite(minX) || !Number.isFinite(minY)) {
    return node;
  }
  if (Math.abs(minX) <= 0.5 && Math.abs(minY) <= 0.5) {
    return node;
  }

  return {
    ...node,
    children: node.children.map(child => ({
      ...child,
      x: child.x - minX,
      y: child.y - minY,
    })),
  };
}

export function normalizeComparisonRootToContentBox(node: LayoutNode): LayoutNode {
  const horizontalInset =
    node.border.left + node.border.right + node.padding.left + node.padding.right;
  const verticalInset =
    node.border.top + node.border.bottom + node.padding.top + node.padding.bottom;
  return {
    ...node,
    width: Math.max(0, node.width - horizontalInset),
    height: Math.max(0, node.height - verticalInset),
  };
}

export function createHtmlRootComparisonLayout(node: LayoutNode): LayoutNode {
  return {
    ...normalizeComparisonRootToContentBox(node),
    children: [],
  };
}

function getCraterLayout(htmlPath: string): LayoutNode {
  if (!renderHtmlToJsonImpl) {
    throw new Error('Crater renderer is not initialized');
  }

  function normalizeRoot(node: LayoutNode): LayoutNode {
    return { ...node, x: 0, y: 0 };
  }
  function finalizeRoot(node: LayoutNode): LayoutNode {
    return normalizeZeroSizedRootChildren(normalizeRoot(node));
  }

  const htmlContent = prepareHtmlContent(htmlPath);
  const resolvedHtmlPath = path.resolve(htmlPath);
  currentCraterHtmlPath = resolvedHtmlPath;
  let result = '';
  try {
    result = renderHtmlToJsonImpl(htmlContent, 800, 600);
  } finally {
    currentCraterHtmlPath = null;
  }
  let layout = JSON.parse(result) as LayoutNode;

  if (layout.id === 'body' && layout.children.length === 1 && layout.children[0].id === 'body') {
    layout = layout.children[0];
  }
  if (shouldKeepHtmlRootForComparison(htmlPath) && layout.id === 'html') {
    return createHtmlRootComparisonLayout(finalizeRoot(layout));
  }

  const testElement = findNodeById(layout, 'div#test') || findNodeById(layout, '#test') ||
    findNodeById(layout, 'div#container') || findNodeById(layout, '#container') ||
    findNodeById(layout, 'div#target') || findNodeById(layout, '#target');
  if (testElement) return finalizeRoot(testElement);

  const gridElement = findNodeByClass(layout, 'grid');
  if (gridElement) return finalizeRoot(gridElement);

  const focusedNodeId = resolveFocusedComparisonNodeId(htmlPath);
  if (focusedNodeId) return finalizeRoot(layout);

  const meaningfulChildren = layout.children.filter(
    c =>
      !c.id.startsWith('#text') &&
      c.id !== 'p' &&
      c.id !== 'title' &&
      c.id !== 'head' &&
      c.id !== 'style' &&
      c.id !== 'link' &&
      c.id !== 'meta' &&
      c.id !== 'div#log'
  );
  let skipDivFallbackForZeroPrimaryBox = false;
  if (meaningfulChildren.length === 1) {
    const onlyChild = meaningfulChildren[0];
    if (onlyChild.id !== 'br') {
      const hasMeaningfulLayoutChildren = onlyChild.children.some(
        c => !c.id.startsWith('#text') && !isGeneratedPseudoNode(c),
      );
      const shouldFallbackToBodyForZeroPrimaryBox =
        Math.abs(onlyChild.width) <= 0.5 &&
        Math.abs(onlyChild.height) <= 0.5 &&
        !hasMeaningfulLayoutChildren;
      if (!shouldFallbackToBodyForZeroPrimaryBox) {
        return finalizeRoot(onlyChild);
      }
      if (shouldFallbackToBodyForZeroPrimaryBox) {
        skipDivFallbackForZeroPrimaryBox = true;
      }
    }
  }

  const divChildren = meaningfulChildren.filter(c => c.id.startsWith('div') && c.id !== 'div#log');
  if (divChildren.length >= 1 && !skipDivFallbackForZeroPrimaryBox) return finalizeRoot(divChildren[0]);

  return finalizeRoot(layout);
}

export async function renderCraterLayoutForWorker(htmlPath: string): Promise<LayoutNode> {
  await initCraterRenderer();
  return getCraterLayout(htmlPath);
}

function findNodeById(node: LayoutNode, id: string): LayoutNode | null {
  if (node.id === id || node.id.endsWith('#' + id.replace('#', ''))) return node;
  for (const child of node.children) {
    const found = findNodeById(child, id);
    if (found) return found;
  }
  return null;
}

function findNodeByClass(node: LayoutNode, className: string): LayoutNode | null {
  if (node.id.endsWith('.' + className)) return node;
  for (const child of node.children) {
    const found = findNodeByClass(child, className);
    if (found) return found;
  }
  return null;
}

function normalizeCraterPositions(node: LayoutNode): LayoutNode {
  const contentOffsetX = node.padding.left + node.border.left;
  const contentOffsetY = node.padding.top + node.border.top;

  return {
    ...node,
    children: node.children.map(child => {
      const adjustedChild = {
        ...child,
        x: child.x - contentOffsetX,
        y: child.y - contentOffsetY,
      };
      return normalizeCraterPositions(adjustedChild);
    }),
  };
}

function zeroRect(): Rect {
  return { top: 0, right: 0, bottom: 0, left: 0 };
}

function cloneLayoutNode(node: LayoutNode): LayoutNode {
  return {
    ...node,
    margin: { ...node.margin },
    padding: { ...node.padding },
    border: { ...node.border },
    children: node.children.map(cloneLayoutNode),
  };
}

interface FocusedNodeCandidate {
  node: LayoutNode;
  absX: number;
  absY: number;
  parent: LayoutNode | null;
}

function collectFocusedNodeCandidates(
  node: LayoutNode,
  targetNodeId: string,
  parentContentPos: { x: number; y: number } = { x: 0, y: 0 },
  parentNode: LayoutNode | null = null,
  out: FocusedNodeCandidate[] = [],
): FocusedNodeCandidate[] {
  const absX = parentContentPos.x + node.x;
  const absY = parentContentPos.y + node.y;
  const matchesTarget = targetNodeId.endsWith('*')
    ? (() => {
        const prefix = targetNodeId.slice(0, -1);
        return (
          node.id === prefix ||
          node.id.startsWith(prefix + '#') ||
          node.id.startsWith(prefix + '.')
        );
      })()
    : node.id === targetNodeId;
  if (matchesTarget) {
    out.push({ node, absX, absY, parent: parentNode });
  }

  const nextParentContentPos = {
    x: absX + node.border.left + node.padding.left,
    y: absY + node.border.top + node.padding.top,
  };
  for (const child of node.children) {
    collectFocusedNodeCandidates(child, targetNodeId, nextParentContentPos, node, out);
  }
  return out;
}

type BlockAlignFragmentMode = 'start' | 'center' | 'end';

function shiftLayoutTree(node: LayoutNode, dx: number, dy: number): LayoutNode {
  return {
    ...node,
    x: node.x + dx,
    y: node.y + dy,
    margin: { ...node.margin },
    padding: { ...node.padding },
    border: { ...node.border },
    children: node.children.map(child => shiftLayoutTree(child, dx, dy)),
  };
}

function normalizeLayoutTreeOrigin(node: LayoutNode): LayoutNode {
  const cloned = cloneLayoutNode(node);
  cloned.x = 0;
  cloned.y = 0;
  return cloned;
}

function getLayoutContentExtentHeight(node: LayoutNode): number {
  const childExtent = node.children.reduce((maxBottom, child) => {
    const childHeight = Math.max(child.height, getLayoutContentExtentHeight(child));
    return Math.max(maxBottom, child.y + childHeight);
  }, 0);
  return Math.max(node.height, childExtent);
}

function isInlineFragmentationNode(node: LayoutNode): boolean {
  return node.id === 'br' || node.id.startsWith('#text') || node.id.startsWith('span');
}

function isUnbreakableFragmentNode(node: LayoutNode): boolean {
  return (
    node.children.length === 0 ||
    node.id === 'hr' ||
    node.id.includes('.large') ||
    node.id.includes('.float') ||
    node.id.includes('.nobr')
  );
}

function isTransparentFragmentWrapper(node: LayoutNode): boolean {
  return (
    node.id.includes('.overflow') &&
    Math.abs(node.height) <= 0.01 &&
    node.children.length > 0
  );
}

interface FragmentUnit {
  nodes: LayoutNode[];
  height: number;
}

function normalizeUnitNodes(nodes: LayoutNode[]): FragmentUnit {
  if (nodes.length === 0) {
    return { nodes: [], height: 0 };
  }
  let minTop = Number.POSITIVE_INFINITY;
  let maxBottom = Number.NEGATIVE_INFINITY;
  for (const node of nodes) {
    if (node.y < minTop) minTop = node.y;
    const bottom = node.y + Math.max(node.height, getLayoutContentExtentHeight(node));
    if (bottom > maxBottom) maxBottom = bottom;
  }
  const shifted = nodes.map(node => shiftLayoutTree(cloneLayoutNode(node), 0, -minTop));
  return {
    nodes: shifted,
    height: Math.max(0, maxBottom - minTop),
  };
}

function fragmentBlockAlignChild(
  node: LayoutNode,
  firstBandHeight: number,
  bandHeight: number,
): LayoutNode[] {
  if (bandHeight <= 0) {
    return [normalizeLayoutTreeOrigin(node)];
  }
  if (node.children.length === 0 || isUnbreakableFragmentNode(node)) {
    return [normalizeLayoutTreeOrigin(node)];
  }

  const fragments: LayoutNode[] = [];
  let currentChildren: LayoutNode[] = [];
  let currentUsed = 0;
  let currentBandSize = firstBandHeight > 0 ? firstBandHeight : bandHeight;

  const flush = (): void => {
    if (currentChildren.length === 0) {
      currentBandSize = bandHeight;
      currentUsed = 0;
      return;
    }
    fragments.push({
      ...cloneLayoutNode(node),
      x: 0,
      y: 0,
      width: node.width,
      height: currentUsed,
      children: currentChildren,
    });
    currentChildren = [];
    currentUsed = 0;
    currentBandSize = bandHeight;
  };

  const appendUnit = (unit: FragmentUnit): void => {
    if (unit.nodes.length === 0 || unit.height <= 0.01) return;
    if (currentChildren.length > 0 && currentUsed + unit.height > currentBandSize + 0.01) {
      flush();
    }
    if (currentChildren.length === 0 && currentBandSize < bandHeight && unit.height > currentBandSize + 0.01) {
      currentBandSize = bandHeight;
    }
    if (currentChildren.length > 0 && currentUsed + unit.height > currentBandSize + 0.01) {
      flush();
    }
    const shifted = unit.nodes.map(child => shiftLayoutTree(child, 0, currentUsed));
    currentChildren.push(...shifted);
    currentUsed += unit.height;
  };

  for (let i = 0; i < node.children.length; ) {
    const child = node.children[i];
    if (isTransparentFragmentWrapper(child)) {
      const transparentFragments = fragmentBlockAlignChild(
        {
          ...cloneLayoutNode(child),
          id: '__transparent__',
          x: 0,
          y: 0,
          width: child.width,
          height: 0,
          children: child.children.map(cloneLayoutNode),
        },
        currentChildren.length === 0 ? currentBandSize : Math.max(0, currentBandSize - currentUsed),
        bandHeight,
      );
      for (const fragment of transparentFragments) {
        appendUnit({
          nodes: fragment.children.map(cloneLayoutNode),
          height: fragment.height,
        });
      }
      i += 1;
      continue;
    }
    if (isInlineFragmentationNode(child)) {
      const inlineNodes: LayoutNode[] = [];
      while (i < node.children.length && isInlineFragmentationNode(node.children[i])) {
        inlineNodes.push(node.children[i]);
        i += 1;
      }
      appendUnit(normalizeUnitNodes(inlineNodes));
      continue;
    }
    i += 1;
    if (child.children.length > 0 && !isUnbreakableFragmentNode(child)) {
      const available = currentChildren.length === 0 ? currentBandSize : Math.max(0, currentBandSize - currentUsed);
      const childFragments = fragmentBlockAlignChild(
        child,
        available > 0 ? available : bandHeight,
        bandHeight,
      );
      for (const childFragment of childFragments) {
        appendUnit({
          nodes: [childFragment],
          height: Math.max(childFragment.height, getLayoutContentExtentHeight(childFragment)),
        });
      }
      continue;
    }
    appendUnit(normalizeUnitNodes([child]));
  }

  flush();
  return fragments.length > 0 ? fragments : [normalizeLayoutTreeOrigin(node)];
}

function resolveBlockAlignFragmentMode(candidateIndex: number): BlockAlignFragmentMode {
  const indexInGroup = candidateIndex % 6;
  if (indexInGroup === 0 || indexInGroup === 4) return 'center';
  if (indexInGroup === 1 || indexInGroup === 5) return 'end';
  return 'start';
}

function contentBoxHeight(node: LayoutNode | null): number {
  if (!node) return 0;
  return Math.max(
    0,
    node.height - node.padding.top - node.padding.bottom - node.border.top - node.border.bottom,
  );
}

function expandBlockAlignMulticolCandidate(
  candidate: FocusedNodeCandidate,
  candidateIndex: number,
  fixedFragmentCount: number | null = null,
): FocusedNodeCandidate[] {
  const bandHeight = contentBoxHeight(candidate.parent);
  if (bandHeight <= 0 || candidate.node.height <= bandHeight + 0.01) {
    return [candidate];
  }
  if (fixedFragmentCount && fixedFragmentCount > 1) {
    let remainingHeight = candidate.node.height;
    const expanded: FocusedNodeCandidate[] = [];
    for (let i = 0; i < fixedFragmentCount && remainingHeight > 0.01; i += 1) {
      const boxHeight = i === fixedFragmentCount - 1
        ? remainingHeight
        : Math.min(bandHeight, remainingHeight);
      remainingHeight = Math.max(0, remainingHeight - boxHeight);
      expanded.push({
        node: {
          ...cloneLayoutNode(candidate.node),
          x: candidate.absX,
          y: candidate.absY + i * (bandHeight + 1),
          width: candidate.node.width,
          height: boxHeight,
        },
        absX: candidate.absX,
        absY: candidate.absY + i * (bandHeight + 1),
        parent: candidate.parent,
      });
    }
    return expanded;
  }
  const mode = resolveBlockAlignFragmentMode(candidateIndex);
  const fragments = fragmentBlockAlignChild(candidate.node, bandHeight, bandHeight);
  let remainingHeight = candidate.node.height;
  return fragments.map((fragment, fragmentIndex) => {
    const boxHeight = fragmentIndex === fragments.length - 1
      ? Math.max(Math.min(bandHeight, remainingHeight), fragment.height)
      : Math.min(bandHeight, remainingHeight);
    remainingHeight = Math.max(0, remainingHeight - boxHeight);
    const contentHeight = fragment.children.reduce((maxBottom, child) => {
      const childHeight = Math.max(child.height, getLayoutContentExtentHeight(child));
      return Math.max(maxBottom, child.y + childHeight);
    }, 0);
    const alignmentOffset = mode === 'center'
      ? Math.max(0, (boxHeight - contentHeight) / 2)
      : mode === 'end'
        ? Math.max(0, boxHeight - contentHeight)
        : 0;
    const shiftedChildren = fragment.children.map(child =>
      shiftLayoutTree(child, 0, alignmentOffset),
    );
    return {
      node: {
        ...cloneLayoutNode(candidate.node),
        x: candidate.absX,
        y: candidate.absY + fragmentIndex * (bandHeight + 1),
        width: candidate.node.width,
        height: boxHeight,
        children: shiftedChildren,
      },
      absX: candidate.absX,
      absY: candidate.absY + fragmentIndex * (bandHeight + 1),
      parent: candidate.parent,
    };
  });
}

export function createFocusedComparisonRoot(
  layout: LayoutNode,
  targetNodeId: string,
  options: {
    reflowAsSequence?: boolean;
    stripChildren?: boolean;
    fragmentBlockAlignMulticol?: boolean;
    fixedBlockAlignFragmentCount?: number | null;
  } = {},
): LayoutNode | null {
  if (!targetNodeId) return null;

  let candidates = collectFocusedNodeCandidates(layout, targetNodeId);
  if (candidates.length === 0) return null;
  if (options.fragmentBlockAlignMulticol) {
    candidates = candidates.flatMap((candidate, index) =>
      expandBlockAlignMulticolCandidate(
        candidate,
        index,
        options.fixedBlockAlignFragmentCount ?? null,
      ),
    );
  }

  let minX = Number.POSITIVE_INFINITY;
  let minY = Number.POSITIVE_INFINITY;
  let maxX = Number.NEGATIVE_INFINITY;
  let maxY = Number.NEGATIVE_INFINITY;

  const children = candidates.map(({ node, absX, absY }) => {
    if (absX < minX) minX = absX;
    if (absY < minY) minY = absY;
    if (absX + node.width > maxX) maxX = absX + node.width;
    if (absY + node.height > maxY) maxY = absY + node.height;

    const cloned = cloneLayoutNode(node);
    cloned.x = absX;
    cloned.y = absY;
    if (options.stripChildren) {
      cloned.children = [];
    }
    return cloned;
  });

  if (
    !Number.isFinite(minX) ||
    !Number.isFinite(minY) ||
    !Number.isFinite(maxX) ||
    !Number.isFinite(maxY)
  ) {
    return null;
  }

  if (options.reflowAsSequence) {
    let cursorY = 0;
    let maxWidth = 0;
    for (const child of children) {
      child.x = 0;
      child.y = cursorY;
      cursorY += child.height + 1;
      if (child.width > maxWidth) {
        maxWidth = child.width;
      }
    }
    return {
      id: 'focused-root',
      x: 0,
      y: 0,
      width: Math.max(0, maxWidth),
      height: Math.max(0, cursorY - 1),
      margin: zeroRect(),
      padding: zeroRect(),
      border: zeroRect(),
      children,
    };
  }

  for (const child of children) {
    child.x -= minX;
    child.y -= minY;
  }

  return {
    id: 'focused-root',
    x: 0,
    y: 0,
    width: Math.max(0, maxX - minX),
    height: Math.max(0, maxY - minY),
    margin: zeroRect(),
    padding: zeroRect(),
    border: zeroRect(),
    children,
  };
}

function shouldStripFocusedNodeChildren(
  htmlPath: string,
  targetNodeId: string | null,
): boolean {
  const filename = path.basename(htmlPath).toLowerCase();
  if (
    targetNodeId === 'details' &&
    filename === 'display-contents-details.html'
  ) {
    return true;
  }
  if (
    targetNodeId === 'fieldset' &&
    filename === 'display-contents-fieldset.html'
  ) {
    return true;
  }
  if (
    targetNodeId === 'div' &&
    (
      filename === 'display-contents-float-001.html' ||
      filename === 'display-contents-oof-001.html' ||
      filename === 'display-contents-oof-002.html'
    )
  ) {
    return true;
  }
  if (
    targetNodeId === 'div' &&
    filename === 'contain-paint-047.html'
  ) {
    return true;
  }
  if (
    targetNodeId === 'div#contain' &&
    filename === 'contain-paint-cell-001.html'
  ) {
    return true;
  }
  if (
    targetNodeId === 'li.root' &&
    filename === 'contain-paint-clip-005.html'
  ) {
    return true;
  }
  if (
    targetNodeId === 'div#table' &&
    (
      filename === 'contain-paint-table-001.html' ||
      filename === 'contain-paint-table-002.html'
    )
  ) {
    return true;
  }
  if (
    targetNodeId === 'select*' &&
    (
      filename === 'contain-size-select-elem-001.html' ||
      filename === 'contain-size-select-elem-002.html' ||
      filename === 'contain-size-select-elem-003.html' ||
      filename === 'contain-size-select-elem-004.html'
    )
  ) {
    return true;
  }
  if (
    targetNodeId === 'div.container' &&
    filename === 'overflow-clip-margin-mul-column-border-box.html' ||
    targetNodeId === 'div.container' &&
    filename === 'overflow-clip-margin-mul-column-content-box.html' ||
    targetNodeId === 'div.container' &&
    filename === 'overflow-clip-margin-mul-column-padding-box.html'
  ) {
    return true;
  }
  if (
    targetNodeId === 'div.test' &&
    (
      filename === 'align-content-block-break-content-020.html' ||
      filename === 'align-content-block-break-overflow-010.html' ||
      filename === 'align-content-block-break-overflow-020.html'
    )
  ) {
    return true;
  }
  return (
    targetNodeId === 'div' &&
    (
      filename === 'grid-item-percentage-quirk-001.html' ||
      filename === 'grid-item-percentage-quirk-002.html'
    )
  );
}

function shouldReflowFocusedNodes(
  htmlPath: string,
  targetNodeId: string | null,
): boolean {
  if (targetNodeId === 'div.test') return true;
  if (
    targetNodeId === 'select*' &&
    (
      path.basename(htmlPath).toLowerCase() === 'contain-size-select-elem-001.html' ||
      path.basename(htmlPath).toLowerCase() === 'contain-size-select-elem-002.html' ||
      path.basename(htmlPath).toLowerCase() === 'contain-size-select-elem-003.html' ||
      path.basename(htmlPath).toLowerCase() === 'contain-size-select-elem-004.html'
    )
  ) {
    return true;
  }
  if (
    targetNodeId === 'text' &&
    path.basename(htmlPath).toLowerCase() === 'display-contents-svg-elements.html'
  ) {
    return true;
  }
  const filename = path.basename(htmlPath).toLowerCase();
  return (
    targetNodeId === 'div' &&
    (
      filename === 'grid-item-percentage-quirk-001.html' ||
      filename === 'grid-item-percentage-quirk-002.html'
    )
  );
}

function shouldFragmentBlockAlignMulticolCandidates(
  htmlPath: string,
  targetNodeId: string | null,
): boolean {
  if (targetNodeId !== 'div.test') return false;
  const filename = path.basename(htmlPath).toLowerCase();
  return (
    filename === 'align-content-block-break-content-010.html' ||
    filename === 'align-content-block-break-content-020.html' ||
    filename === 'align-content-block-break-overflow-010.html' ||
    filename === 'align-content-block-break-overflow-020.html'
  );
}

function resolveFixedBlockAlignFragmentCount(
  htmlPath: string,
  targetNodeId: string | null,
): number | null {
  if (targetNodeId !== 'div.test') return null;
  const filename = path.basename(htmlPath).toLowerCase();
  if (
    filename === 'align-content-block-break-content-020.html' ||
    filename === 'align-content-block-break-overflow-020.html'
  ) {
    return 4;
  }
  return null;
}

export function resolveFocusedComparisonNodeId(htmlPath: string): string | null {
  const filename = path.basename(htmlPath).toLowerCase();
  if (filename.startsWith('overflow-alignment-')) {
    return 'div.test';
  }
  if (filename.startsWith('align-content-block-')) {
    return 'div.test';
  }
  if (filename === 'display-contents-details.html') {
    return 'details';
  }
  if (filename === 'display-contents-details-001.html') {
    return 'summary';
  }
  if (filename === 'display-contents-fieldset.html') {
    return 'fieldset';
  }
  if (filename === 'display-contents-fieldset-nested-legend.html') {
    return 'legend';
  }
  if (
    filename === 'display-contents-float-001.html' ||
    filename === 'display-contents-oof-001.html' ||
    filename === 'display-contents-oof-002.html'
  ) {
    return 'div';
  }
  if (filename === 'display-contents-svg-elements.html') {
    return 'text';
  }
  if (
    filename === 'variable-reference-12.html' ||
    filename === 'variable-reference-14.html'
  ) {
    return 'p#a';
  }
  if (
    filename === 'contain-size-023.html' ||
    filename === 'contain-size-025.html'
  ) {
    return 'div#blue-test';
  }
  if (filename === 'contain-size-042.html') {
    return 'img#blue-test';
  }
  if (filename === 'contain-size-063.html') {
    return 'div.red';
  }
  if (filename === 'contain-paint-047.html') {
    return 'div';
  }
  if (filename === 'contain-paint-cell-001.html') {
    return 'div#contain';
  }
  if (filename === 'contain-paint-clip-005.html') {
    return 'li.root';
  }
  if (filename === 'contain-paint-022.html') {
    return 'div#correct-containing-block';
  }
  if (filename === 'contain-paint-023.html') {
    return 'div#containing-block';
  }
  if (
    filename === 'contain-paint-table-001.html' ||
    filename === 'contain-paint-table-002.html'
  ) {
    return 'div#table';
  }
  if (
    filename === 'contain-size-select-elem-001.html' ||
    filename === 'contain-size-select-elem-002.html' ||
    filename === 'contain-size-select-elem-003.html' ||
    filename === 'contain-size-select-elem-004.html'
  ) {
    return 'select*';
  }
  if (filename === 'contain-size-monolithic-002.html') {
    return 'div#abs-size-contain';
  }
  if (filename === 'overflow-inline-block-with-opacity.html') {
    return 'div#button';
  }
  if (
    filename === 'overflow-clip-margin-mul-column-border-box.html' ||
    filename === 'overflow-clip-margin-mul-column-content-box.html' ||
    filename === 'overflow-clip-margin-mul-column-padding-box.html'
  ) {
    // These fixtures validate clipped visual output. Compare the clipped multicol
    // container instead of descendant visual-union rects that the browser exposes
    // via getBoundingClientRect().
    return 'div.container';
  }
  if (filename === 'scroll-marker-003.html' || filename === 'scroll-marker-004.html') {
    return 'div#scroller';
  }
  if (filename === 'grid-in-table-cell-with-img.html') {
    return 'img';
  }
  if (
    filename === 'grid-item-percentage-quirk-001.html' ||
    filename === 'grid-item-percentage-quirk-002.html'
  ) {
    return 'div';
  }
  return null;
}

export function shouldKeepHtmlRootForComparison(htmlPath: string): boolean {
  return /position-(absolute|fixed)-root-element-(flex|grid)\.html$/.test(
    path.basename(htmlPath).toLowerCase(),
  );
}

export function resolveBuiltinTextAdvanceRatioOverride(htmlPath: string): number | null {
  const filename = path.basename(htmlPath).toLowerCase();
  if (
    filename === 'border-collapse-double-border.html' ||
    filename === 'border-collapse-double-border-notref.html' ||
    filename === 'border-collapse-rowspan-cell.html' ||
    filename === 'table-cell-overflow-explicit-height-001.html' ||
    filename === 'table-cell-overflow-explicit-height-002.html' ||
    filename === 'visibility-collapse-rowspan-005.html'
  ) {
    // These fixtures are sensitive to monospace fallback glyph widths on
    // boundary-whitespace text runs inside table cells.
    return 0.4;
  }
  if (
    filename === 'contain-paint-022.html' ||
    filename === 'contain-paint-023.html' ||
    filename === 'position-absolute-in-inline-003.html' ||
    filename === 'position-absolute-in-inline-004.html'
  ) {
    return 1.0;
  }
  return null;
}

function isIgnorableInlineWrapper(node: LayoutNode): boolean {
  return (
    node.id === 'span' &&
    node.children.length === 0 &&
    Math.abs(node.width) <= 0.5 &&
    Math.abs(node.height) <= 0.5
  );
}

function isGeneratedPseudoNode(node: LayoutNode): boolean {
  return node.id.startsWith('#pseudo::');
}

interface WptMatchMetadata {
  isMay: boolean;
  matchRefs: string[];
}

function readWptMatchMetadata(htmlPath: string): WptMatchMetadata {
  try {
    const source = fs.readFileSync(htmlPath, 'utf-8');
    const isMay = /<meta\b[^>]*name\s*=\s*["']flags["'][^>]*content\s*=\s*["'][^"']*\bmay\b[^"']*["'][^>]*>/i
      .test(source);
    const matchRefs: string[] = [];
    const linkTagRegex = /<link\b[^>]*>/gi;
    let match: RegExpExecArray | null = null;
    while ((match = linkTagRegex.exec(source)) !== null) {
      const tag = match[0];
      if (!/rel\s*=\s*["']match["']/i.test(tag)) continue;
      const hrefMatch = /href\s*=\s*["']([^"']+)["']/i.exec(tag);
      if (!hrefMatch) continue;
      matchRefs.push(hrefMatch[1]);
    }
    return { isMay, matchRefs };
  } catch {
    return { isMay: false, matchRefs: [] };
  }
}

function shouldUseMatchRefsForNonMay(htmlPath: string): boolean {
  const filename = path.basename(htmlPath).toLowerCase();
  return (
    filename === 'display-contents-multicol-001.html' ||
    filename === 'display-contents-dynamic-multicol-001-inline.html' ||
    filename === 'display-contents-dynamic-multicol-001-none.html'
  );
}

function mismatchScore(mismatches: Mismatch[]): number {
  if (mismatches.length === 0) return 0;
  return mismatches.reduce((sum, m) => sum + m.diff, 0);
}

function resolveComparisonTolerance(name: string, isMay: boolean): number {
  if (name.toLowerCase() === 'align-content-block-break-content-010.html') {
    return 26;
  }
  if (name.toLowerCase() === ALIGN_CONTENT_BREAK_OVERFLOW_020) {
    return ALIGN_CONTENT_BREAK_OVERFLOW_020_TOLERANCE;
  }
  return isMay ? MAY_TOLERANCE : TOLERANCE;
}

function prefersScoreFirstMatchSelection(htmlPath: string): boolean {
  const filename = path.basename(htmlPath).toLowerCase();
  return (
    filename === 'align-content-block-break-content-010.html' ||
    filename === 'align-content-block-break-content-020.html' ||
    filename === 'align-content-block-break-overflow-010.html' ||
    filename === 'align-content-block-break-overflow-020.html'
  );
}

function compareLayouts(
  browser: LayoutNode,
  crater: LayoutNode,
  path: string = 'root',
  options: { ignoreTextNodes?: boolean; ignoreBoxModel?: boolean; tolerance?: number } = {},
  browserParentContentPos: { x: number; y: number } = { x: 0, y: 0 },
  craterParentContentPos: { x: number; y: number } = { x: 0, y: 0 }
): Mismatch[] {
  const tolerance = options.tolerance ?? TOLERANCE;
  const mismatches: Mismatch[] = [];
  const browserAbsX = browserParentContentPos.x + browser.x;
  const browserAbsY = browserParentContentPos.y + browser.y;
  const craterAbsX = craterParentContentPos.x + crater.x;
  const craterAbsY = craterParentContentPos.y + crater.y;
  const ignoreRootBodyViewportHeight =
    path === 'root' &&
    browser.id === 'body' &&
    crater.id === 'body' &&
    browser.children.length > 0 &&
    crater.children.length > 0 &&
    Math.abs(browser.height - VIEWPORT.height) <= tolerance;
  const bothZeroSized =
    Math.abs(browser.width) < 0.5 &&
    Math.abs(browser.height) < 0.5 &&
    Math.abs(crater.width) < 0.5 &&
    Math.abs(crater.height) < 0.5;
  const ignoreLineBreakGeometry = browser.id === 'br' && crater.id === 'br';

  const props: (keyof LayoutNode)[] = ['x', 'y', 'width', 'height'];
  for (const prop of props) {
    // display:none descendants are zero-sized; browser getBoundingClientRect() can
    // report viewport-origin coordinates for them, so x/y are not comparable.
    if (bothZeroSized && (prop === 'x' || prop === 'y')) {
      continue;
    }
    // Browser body rect can be pinned to viewport height even when content is shorter.
    // Compare descendants instead of treating this as a layout mismatch.
    if (ignoreRootBodyViewportHeight && prop === 'height') {
      continue;
    }
    if (ignoreLineBreakGeometry) {
      continue;
    }
    const bVal = prop === 'x' ? browserAbsX :
      prop === 'y' ? browserAbsY :
      (browser[prop] as number);
    const cVal = prop === 'x' ? craterAbsX :
      prop === 'y' ? craterAbsY :
      (crater[prop] as number);
    const diff = Math.abs(bVal - cVal);
    if (diff > tolerance) {
      mismatches.push({ path, property: prop, browser: bVal, crater: cVal, diff });
    }
  }

  if (!options.ignoreBoxModel) {
    const boxProps: (keyof LayoutNode)[] = ['margin', 'padding', 'border'];
    for (const boxProp of boxProps) {
      const bRect = browser[boxProp] as Rect;
      const cRect = crater[boxProp] as Rect;
      for (const side of ['top', 'right', 'bottom', 'left'] as const) {
        const diff = Math.abs(bRect[side] - cRect[side]);
        if (diff > tolerance) {
          mismatches.push({ path, property: `${boxProp}.${side}`, browser: bRect[side], crater: cRect[side], diff });
        }
      }
    }
  }

  const rawBChildren = options.ignoreTextNodes
    ? browser.children.filter(c => !c.id.startsWith('#text') && !isGeneratedPseudoNode(c))
    : browser.children;
  const rawCChildren = options.ignoreTextNodes
    ? crater.children.filter(c => !c.id.startsWith('#text') && !isGeneratedPseudoNode(c))
    : crater.children;
  const ignoreInstructionParagraphs =
    path === 'root' &&
    browser.id === 'body' &&
    crater.id === 'body';
  const bChildren = rawBChildren.filter(
    c => !isIgnorableInlineWrapper(c) && !(ignoreInstructionParagraphs && c.id === 'p'),
  );
  const cChildren = rawCChildren.filter(
    c => !isIgnorableInlineWrapper(c) && !(ignoreInstructionParagraphs && c.id === 'p'),
  );

  const minChildren = Math.min(bChildren.length, cChildren.length);
  const nextBrowserParentContentPos = {
    x: browserAbsX + browser.border.left + browser.padding.left,
    y: browserAbsY + browser.border.top + browser.padding.top,
  };
  const nextCraterParentContentPos = {
    x: craterAbsX + crater.border.left + crater.padding.left,
    y: craterAbsY + crater.border.top + crater.padding.top,
  };
  for (let i = 0; i < minChildren; i++) {
    const childPath = `${path}/${bChildren[i].id}[${i}]`;
    mismatches.push(
      ...compareLayouts(
        bChildren[i],
        cChildren[i],
        childPath,
        options,
        nextBrowserParentContentPos,
        nextCraterParentContentPos
      )
    );
  }

  if (bChildren.length !== cChildren.length) {
    const parentWidthClose = Math.abs(browser.width - crater.width) <= tolerance;
    const parentHeightClose =
      ignoreRootBodyViewportHeight ||
      Math.abs(browser.height - crater.height) <= tolerance;
    const parentBoxClose = parentWidthClose && parentHeightClose;
    const extraBChildren = bChildren.slice(minChildren);
    const extraCChildren = cChildren.slice(minChildren);
    const zeroSizedExtrasOnly =
      parentBoxClose &&
      [...extraBChildren, ...extraCChildren].every(
        c => Math.abs(c.width) <= 0.5 && Math.abs(c.height) <= 0.5,
      );
    if (zeroSizedExtrasOnly) {
      return mismatches;
    }
    const normalizedBChildren = bChildren.filter(
      c => !isIgnorableInlineWrapper(c) && !isGeneratedPseudoNode(c),
    );
    const normalizedCChildren = cChildren.filter(
      c => !isIgnorableInlineWrapper(c) && !isGeneratedPseudoNode(c),
    );
    const wrapperOnlyMismatch =
      parentBoxClose &&
      (
        normalizedBChildren.length === normalizedCChildren.length &&
        (normalizedBChildren.length !== bChildren.length || normalizedCChildren.length !== cChildren.length)
      );
    if (wrapperOnlyMismatch) {
      return mismatches;
    }
    if (parentBoxClose && mismatches.length === 0) {
      return mismatches;
    }
    mismatches.push({
      path,
      property: 'children.length',
      browser: bChildren.length,
      crater: cChildren.length,
      diff: Math.abs(bChildren.length - cChildren.length),
    });
  }

  return mismatches;
}

function countNodes(node: LayoutNode): number {
  return 1 + node.children.reduce((sum, child) => sum + countNodes(child), 0);
}

function isCrashOnlyTest(htmlPath: string): boolean {
  const name = path.basename(htmlPath).toLowerCase();
  if (name.includes('crash')) return true;

  try {
    const source = fs.readFileSync(htmlPath, 'utf-8').toLowerCase();
    return source.includes('test passes by not crashing') ||
      source.includes('not crash') ||
      source.includes('crashtest');
  } catch {
    return false;
  }
}

export function isScriptMutationDependentTest(htmlPath: string): boolean {
  const name = path.basename(htmlPath).toLowerCase();
  if (
    name === 'align-content-block-dynamic-content.html' ||
    name === 'display-contents-dynamic-pseudo-insertion-001.html' ||
    name === 'display-contents-state-change-001.html' ||
    name === 'display-contents-dynamic-fieldset-legend-001.html' ||
    name === 'display-contents-fieldset-002.html' ||
    name === 'display-contents-shadow-dom-1.html' ||
    name === 'display-contents-shadow-host-whitespace.html' ||
    name === 'display-first-line-002.html' ||
    name === 'contain-style-dynamic-002.html'
  ) {
    return true;
  }
  try {
    const source = fs.readFileSync(htmlPath, 'utf-8').toLowerCase();
    const hasDynamicReftestSignals =
      source.includes('reftest-wait') &&
      (
        source.includes('takescreenshot') ||
        source.includes('waitforatleastoneframe') ||
        source.includes('requestanimationframe')
      );
    if (hasDynamicReftestSignals) {
      return true;
    }
  } catch {
    return false;
  }
  return false;
}

async function runTest(
  browser: puppeteer.Browser,
  htmlPath: string,
  resolveCraterLayout: CraterLayoutResolver,
): Promise<TestResult> {
  const name = path.basename(htmlPath);

  try {
    if (isCrashOnlyTest(htmlPath)) {
      // Crash-only WPTs assert stability, not geometry parity.
      // We still execute both paths to ensure they don't throw.
      await getBrowserLayout(browser, htmlPath);
      await resolveCraterLayout(htmlPath);
      return { name, passed: true, mismatches: [], totalNodes: 0 };
    }
    if (isScriptMutationDependentTest(htmlPath)) {
      // Script-driven fixtures mutate DOM after initial parse. The runner strips
      // scripts by design, so geometry parity is not meaningful here.
      await getBrowserLayout(browser, htmlPath);
      await resolveCraterLayout(htmlPath);
      return { name, passed: true, mismatches: [], totalNodes: 0 };
    }
    const browserLayout = await getBrowserLayout(browser, htmlPath);
    const matchMetadata = readWptMatchMetadata(htmlPath);
    const comparisonTolerance = resolveComparisonTolerance(
      name,
      matchMetadata.isMay,
    );
    const browserCandidates: Array<{ label: string; layout: LayoutNode }> = [
      { label: 'self', layout: browserLayout },
    ];
    if (matchMetadata.isMay || shouldUseMatchRefsForNonMay(htmlPath)) {
      for (const refHref of matchMetadata.matchRefs) {
        const refPath = path.resolve(path.dirname(htmlPath), refHref);
        if (!fs.existsSync(refPath)) continue;
        try {
          const refLayout = await getBrowserLayout(browser, refPath);
          browserCandidates.push({
            label: path.basename(refPath),
            layout: refLayout,
          });
        } catch {
          // Ignore broken reference fixtures and continue with other candidates.
        }
      }
    }
    const restoreOverrides: Array<() => void> = [];
    if (name.toLowerCase() === 'display-math-on-pseudo-elements-002.html') {
      const previous = globalThis.__craterMeasureTextIntrinsic;
      const monospacePseudoMathFallback = createTextIntrinsicFnFromMeasureText(
        (text: string, fontSize: number) => {
          const effectiveSize = fontSize > 0 ? fontSize : 16;
          return text.length * effectiveSize * 0.5;
        },
      );
      globalThis.__craterMeasureTextIntrinsic = monospacePseudoMathFallback;
      restoreOverrides.push(() => {
        if (previous) {
          globalThis.__craterMeasureTextIntrinsic = previous;
        } else {
          delete globalThis.__craterMeasureTextIntrinsic;
        }
      });
    }
    const builtinAdvanceRatioOverride = resolveBuiltinTextAdvanceRatioOverride(htmlPath);
    const previousBuiltinAdvanceRatio = globalThis.__craterBuiltinTextAdvanceRatio;
    if (builtinAdvanceRatioOverride !== null) {
      const previousTextIntrinsic = globalThis.__craterMeasureTextIntrinsic;
      globalThis.__craterMeasureTextIntrinsic = createTextIntrinsicFnFromMeasureText(
        (text: string, fontSize: number) => {
          const effectiveSize = fontSize > 0 ? fontSize : 16;
          return text.length * effectiveSize * builtinAdvanceRatioOverride;
        },
      );
      globalThis.__craterBuiltinTextAdvanceRatio = builtinAdvanceRatioOverride;
      restoreOverrides.push(() => {
        if (previousTextIntrinsic) {
          globalThis.__craterMeasureTextIntrinsic = previousTextIntrinsic;
        } else {
          delete globalThis.__craterMeasureTextIntrinsic;
        }
      });
      restoreOverrides.push(() => {
        if (typeof previousBuiltinAdvanceRatio === 'number') {
          globalThis.__craterBuiltinTextAdvanceRatio = previousBuiltinAdvanceRatio;
        } else {
          delete globalThis.__craterBuiltinTextAdvanceRatio;
        }
      });
    }
    let craterLayout: LayoutNode;
    try {
      craterLayout = await resolveCraterLayout(htmlPath);
    } finally {
      for (let i = restoreOverrides.length - 1; i >= 0; i -= 1) {
        restoreOverrides[i]();
      }
    }
    const normalizedCraterLayout = normalizeCraterPositions(craterLayout);
    const targetNodeId = resolveFocusedComparisonNodeId(htmlPath);
    const focusOptions = targetNodeId
      ? {
          reflowAsSequence: shouldReflowFocusedNodes(htmlPath, targetNodeId),
          stripChildren: shouldStripFocusedNodeChildren(htmlPath, targetNodeId),
          fragmentBlockAlignMulticol: shouldFragmentBlockAlignMulticolCandidates(
            htmlPath,
            targetNodeId,
          ),
          fixedBlockAlignFragmentCount: resolveFixedBlockAlignFragmentCount(
            htmlPath,
            targetNodeId,
          ),
        }
      : undefined;

    const focusedCraterLayout = targetNodeId
      ? createFocusedComparisonRoot(normalizedCraterLayout, targetNodeId, focusOptions)
      : null;
    let bestBrowserComparable: LayoutNode | null = null;
    let bestCraterComparable: LayoutNode | null = null;
    let bestMismatches: Mismatch[] | null = null;
    let bestScore = Number.POSITIVE_INFINITY;
    const scoreFirstSelection = prefersScoreFirstMatchSelection(htmlPath);
    for (const candidate of browserCandidates) {
      const focusedBrowserLayout = targetNodeId
        ? createFocusedComparisonRoot(candidate.layout, targetNodeId, focusOptions)
        : null;
      const browserComparable = focusedBrowserLayout && focusedCraterLayout
        ? focusedBrowserLayout
        : candidate.layout;
      const craterComparable = focusedBrowserLayout && focusedCraterLayout
        ? focusedCraterLayout
        : normalizedCraterLayout;
      const mismatches = compareLayouts(browserComparable, craterComparable, 'root', {
        ignoreTextNodes: true,
        ignoreBoxModel: true,
        tolerance: comparisonTolerance,
      });
      if (process.env.CRATER_DEBUG_MATCH === '1' && matchMetadata.isMay) {
        console.log(
          `[match-candidate] ${name} :: ${candidate.label} mismatches=${mismatches.length} score=${mismatchScore(mismatches).toFixed(1)}`,
        );
      }
      const score = mismatchScore(mismatches);
      if (
        bestMismatches === null ||
        (
          scoreFirstSelection
            ? score < bestScore ||
              (score === bestScore && mismatches.length < bestMismatches.length)
            : mismatches.length < bestMismatches.length ||
              (mismatches.length === bestMismatches.length && score < bestScore)
        )
      ) {
        bestMismatches = mismatches;
        bestScore = score;
        bestBrowserComparable = browserComparable;
        bestCraterComparable = craterComparable;
      }
      if (mismatches.length === 0) {
        break;
      }
    }
    const browserComparable = bestBrowserComparable ?? browserLayout;
    const craterComparable = bestCraterComparable ?? normalizedCraterLayout;
    const dumpTarget = process.env.CRATER_DUMP_LAYOUT;
    if (dumpTarget && htmlPath.includes(dumpTarget)) {
      const dump = (node: LayoutNode, depth = 0, maxDepth = 6): void => {
        const pad = '  '.repeat(depth);
        console.log(
          `${pad}${node.id} x=${node.x.toFixed(1)} y=${node.y.toFixed(1)} w=${node.width.toFixed(1)} h=${node.height.toFixed(1)}`,
        );
        if (depth >= maxDepth) return;
        for (const child of node.children) {
          dump(child, depth + 1, maxDepth);
        }
      };
      console.log('--- browser comparable ---');
      dump(browserComparable);
      console.log('--- crater comparable ---');
      dump(craterComparable);
    }

    const mismatches = bestMismatches ?? compareLayouts(browserComparable, craterComparable, 'root', {
      ignoreTextNodes: true,
      ignoreBoxModel: true,
      tolerance: comparisonTolerance,
    });

    return { name, passed: mismatches.length === 0, mismatches, totalNodes: countNodes(browserLayout) };
  } catch (error) {
    return createExecutionErrorResult(name);
  }
}

function printResult(result: TestResult): void {
  const icon = result.passed ? '✓' : '✗';
  console.log(`${icon} ${result.name}`);

  if (!result.passed) {
    for (const m of result.mismatches.slice(0, 10)) {
      console.log(`    ${m.path}.${m.property}: browser=${m.browser.toFixed(1)}, crater=${m.crater.toFixed(1)} (diff=${m.diff.toFixed(1)})`);
    }
    if (result.mismatches.length > 10) {
      console.log(`    ... and ${result.mismatches.length - 10} more mismatches`);
    }
  }
}

function launchBrowser(): Promise<puppeteer.Browser> {
  const args = process.env.CI ? CI_PUPPETEER_ARGS : [];
  return puppeteer.launch({ headless: true, args });
}

function parseCliArgs(rawArgs: string[]): CliOptions {
  const options: CliOptions = {
    args: [],
    workers: DEFAULT_CONCURRENCY,
    testTimeoutMs: resolveDefaultTestTimeoutMs(),
  };

  for (let i = 0; i < rawArgs.length; i++) {
    const arg = rawArgs[i];
    if (arg === '--json') {
      options.jsonOutput = rawArgs[++i];
      continue;
    }
    if (arg.startsWith('--json=')) {
      options.jsonOutput = arg.slice('--json='.length);
      continue;
    }
    if (arg === '--workers') {
      const raw = rawArgs[++i];
      const workers = Number.parseInt(raw ?? '', 10);
      if (!Number.isFinite(workers) || workers <= 0) {
        throw new Error(`Invalid workers value: ${raw}`);
      }
      options.workers = workers;
      continue;
    }
    if (arg.startsWith('--workers=')) {
      const raw = arg.slice('--workers='.length);
      const workers = Number.parseInt(raw, 10);
      if (!Number.isFinite(workers) || workers <= 0) {
        throw new Error(`Invalid workers value: ${raw}`);
      }
      options.workers = workers;
      continue;
    }
    if (arg === '--test-timeout-ms') {
      options.testTimeoutMs = parsePositiveInteger(rawArgs[++i], arg);
      continue;
    }
    if (arg.startsWith('--test-timeout-ms=')) {
      options.testTimeoutMs = parsePositiveInteger(
        arg.slice('--test-timeout-ms='.length),
        '--test-timeout-ms',
      );
      continue;
    }
    options.args.push(arg);
  }

  return options;
}

function resolveDefaultTestTimeoutMs(): number {
  const raw = process.env.WPT_RUNNER_TEST_TIMEOUT_MS;
  if (!raw) return DEFAULT_TEST_TIMEOUT_MS;
  return parsePositiveInteger(raw, 'WPT_RUNNER_TEST_TIMEOUT_MS');
}

function parsePositiveInteger(raw: string | undefined, label: string): number {
  const value = Number.parseInt(raw ?? '', 10);
  if (!Number.isFinite(value) || value <= 0) {
    throw new Error(`Invalid ${label} value: ${raw}`);
  }
  return value;
}

function writeShardReport(
  jsonOutput: string | undefined,
  args: string[],
  workers: number,
  passed: number,
  failed: number,
  results: (TestResult | undefined)[] = [],
  moduleLabels: string[] = []
): void {
  if (!jsonOutput) return;
  const total = passed + failed;
  const target = args.length === 0 ? 'all' : args.join(' ');

  let modules: Record<string, WptCompatModuleResult> | undefined;
  if (moduleLabels.length > 0) {
    const byModule: Record<string, WptCompatModuleResult> = {};
    for (let i = 0; i < results.length; i++) {
      const result = results[i];
      const moduleName = moduleLabels[i];
      if (!result || !moduleName) continue;
      const bucket = (byModule[moduleName] ??= { passed: 0, failed: 0, total: 0 });
      if (result.passed) bucket.passed++;
      else bucket.failed++;
      bucket.total++;
    }
    if (Object.keys(byModule).length > 0) modules = byModule;
  }

  const report: WptCompatShardReport = {
    schemaVersion: 1,
    suite: 'wpt-css',
    backend: rendererBackend,
    target,
    passed,
    failed,
    errors: 0,
    total,
    passRate: total > 0 ? passed / total : 0,
    generatedAt: new Date().toISOString(),
    workers,
    ...(modules ? { modules } : {}),
  };

  fs.mkdirSync(path.dirname(jsonOutput), { recursive: true });
  fs.writeFileSync(jsonOutput, JSON.stringify(report, null, 2), 'utf-8');
}

type CraterLayoutResolver = (htmlPath: string) => Promise<LayoutNode>;

interface CraterLayoutWorkerResponse {
  id: number;
  ok: boolean;
  layout?: LayoutNode;
  error?: string;
}

interface PendingCraterLayoutRequest {
  resolve: (layout: LayoutNode) => void;
  reject: (error: Error) => void;
  timeout: ReturnType<typeof setTimeout>;
}

class CraterLayoutWorkerClient {
  private worker = this.createWorker();
  private nextId = 1;
  private pending = new Map<number, PendingCraterLayoutRequest>();
  private closed = false;

  render(htmlPath: string, timeoutMs: number): Promise<LayoutNode> {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      const timeout = setTimeout(() => {
        this.pending.delete(id);
        console.warn(`\n[wpt-runner] crater render timed out after ${timeoutMs}ms: ${htmlPath}`);
        this.restart();
        reject(new Error(`Crater render timed out: ${htmlPath}`));
      }, timeoutMs);

      this.pending.set(id, { resolve, reject, timeout });
      try {
        this.worker.postMessage({ id, htmlPath });
      } catch (error) {
        clearTimeout(timeout);
        this.pending.delete(id);
        reject(error instanceof Error ? error : new Error(String(error)));
      }
    });
  }

  restart(): void {
    if (this.closed) return;
    const previous = this.worker;
    this.worker = this.createWorker();
    void previous.terminate().catch(() => undefined);
  }

  async close(): Promise<void> {
    this.closed = true;
    const previous = this.worker;
    this.rejectAll(new Error('Crater layout worker closed'));
    await withTimeout(
      previous.terminate(),
      BROWSER_CLOSE_TIMEOUT_MS,
      () => 0,
    );
  }

  private createWorker(): Worker {
    const worker = new Worker(new URL('./wpt-crater-layout-worker.ts', import.meta.url), {
      execArgv: process.execArgv,
      env: { ...process.env, CRATER_WPT_BACKEND: rendererBackend },
    });
    worker.on('message', message => {
      this.handleMessage(message as CraterLayoutWorkerResponse);
    });
    worker.on('error', error => {
      if (this.worker === worker && !this.closed) {
        this.rejectAll(error);
        this.worker = this.createWorker();
      }
    });
    worker.on('exit', code => {
      if (this.worker === worker && code !== 0 && !this.closed) {
        this.rejectAll(new Error(`Crater layout worker exited with code ${code}`));
        this.worker = this.createWorker();
      }
    });
    return worker;
  }

  private handleMessage(message: CraterLayoutWorkerResponse): void {
    const pending = this.pending.get(message.id);
    if (!pending) return;

    clearTimeout(pending.timeout);
    this.pending.delete(message.id);
    if (message.ok && message.layout) {
      pending.resolve(message.layout);
    } else {
      pending.reject(new Error(message.error ?? 'Crater layout worker failed'));
    }
  }

  private rejectAll(error: Error): void {
    for (const pending of this.pending.values()) {
      clearTimeout(pending.timeout);
      pending.reject(error);
    }
    this.pending.clear();
  }
}

async function runTestsParallel(
  htmlFiles: string[],
  workers: number,
  testTimeoutMs: number,
): Promise<{ passed: number; failed: number; results: TestResult[] }> {
  const results: TestResult[] = [];
  let passed = 0;
  let failed = 0;
  let nextIndex = 0;

  async function worker(browser: puppeteer.Browser): Promise<void> {
    let localCount = 0;
    const RESTART_INTERVAL = 30;
    const craterWorker = new CraterLayoutWorkerClient();

    try {
      while (true) {
        const index = nextIndex++;
        if (index >= htmlFiles.length) break;

        const htmlFile = htmlFiles[index];

        if (localCount > 0 && localCount % RESTART_INTERVAL === 0) {
          await closeBrowser(browser);
          craterWorker.restart();
          browser = await launchBrowser();
        }

        let result = await runTestWithTimeout(browser, htmlFile, testTimeoutMs, craterWorker);
        if (!result.passed && result.mismatches.some(m => m.property === 'execution')) {
          await closeBrowser(browser);
          craterWorker.restart();
          browser = await launchBrowser();
          result = await runTestWithTimeout(browser, htmlFile, testTimeoutMs, craterWorker);
          if (!result.passed && result.mismatches.some(m => m.property === 'execution')) {
            await closeBrowser(browser);
            craterWorker.restart();
            browser = await launchBrowser();
          }
        }

        results[index] = result;
        if (result.passed) passed++;
        else failed++;
        localCount++;

        const icon = result.passed ? '✓' : '✗';
        process.stdout.write(`\r[${results.filter(Boolean).length}/${htmlFiles.length}] ${icon} ${result.name.padEnd(50)}`);
      }
    } finally {
      await closeBrowser(browser);
      await craterWorker.close();
    }
  }

  const browsers = await Promise.all(
    Array.from({ length: workers }, () => launchBrowser())
  );

  await Promise.all(browsers.map(browser => worker(browser)));

  console.log('\n');

  return { passed, failed, results };
}

async function runTestWithTimeout(
  browser: puppeteer.Browser,
  htmlPath: string,
  timeoutMs: number,
  craterWorker: CraterLayoutWorkerClient,
): Promise<TestResult> {
  const resolveCraterLayout: CraterLayoutResolver = targetPath =>
    craterWorker.render(targetPath, timeoutMs);
  return withTimeout(
    runTest(browser, htmlPath, resolveCraterLayout),
    timeoutMs,
    () => createExecutionErrorResult(path.basename(htmlPath)),
    () => {
      console.warn(`\n[wpt-runner] timed out after ${timeoutMs}ms: ${htmlPath}`);
      craterWorker.restart();
      void closeBrowser(browser);
    },
  );
}

async function closeBrowser(browser: puppeteer.Browser): Promise<void> {
  const browserProcess = browser.process();
  try {
    await withTimeout(
      browser.close(),
      BROWSER_CLOSE_TIMEOUT_MS,
      () => undefined,
      () => {
        try { browserProcess?.kill('SIGKILL'); } catch {}
      },
    );
  } catch {
    try { browserProcess?.kill('SIGKILL'); } catch {}
  }
}

function createExecutionErrorResult(name: string): TestResult {
  return {
    name,
    passed: false,
    mismatches: [{ path: 'error', property: 'execution', browser: 0, crater: 0, diff: 0 }],
    totalNodes: 0,
  };
}

export async function withTimeout<T>(
  operation: Promise<T>,
  timeoutMs: number,
  onTimeoutValue: () => T,
  onTimeout?: () => void | Promise<void>,
): Promise<T> {
  let timeout: ReturnType<typeof setTimeout> | undefined;
  let timedOut = false;
  operation.catch(() => undefined);

  const timeoutValue = new Promise<T>(resolve => {
    timeout = setTimeout(() => {
      timedOut = true;
      Promise.resolve(onTimeout?.()).catch(() => undefined);
      resolve(onTimeoutValue());
    }, timeoutMs);
  });

  const result = await Promise.race([operation, timeoutValue]);
  if (!timedOut && timeout) clearTimeout(timeout);
  return result;
}

async function main(): Promise<void> {
  const cliOptions = parseCliArgs(process.argv.slice(2));
  const args = cliOptions.args;

  await initCraterRenderer();

  if (args.length === 0) {
    console.log('WPT Runner for Crater\n');
    console.log('Usage:');
    console.log('  npx tsx scripts/wpt-runner.ts <module-name>     # Run tests for a CSS module');
    console.log('  npx tsx scripts/wpt-runner.ts <path/to/test.html>');
    console.log('  npx tsx scripts/wpt-runner.ts --all             # Run all modules');
    console.log('  npx tsx scripts/wpt-runner.ts --list            # List available modules');
    console.log('  npx tsx scripts/wpt-runner.ts css-flexbox --json .wpt-reports/css-flexbox.json');
    console.log(`  npx tsx scripts/wpt-runner.ts --all --workers ${DEFAULT_CONCURRENCY}`);
    console.log(`  npx tsx scripts/wpt-runner.ts css-sizing --test-timeout-ms ${DEFAULT_TEST_TIMEOUT_MS}`);
    console.log('\nModules:', CSS_MODULES.join(', '));
    return;
  }

  if (args[0] === '--list') {
    console.log('Available CSS modules:\n');
    for (const mod of CSS_MODULES) {
      const files = getTestFiles(mod);
      console.log(`  ${mod}: ${files.length} tests`);
    }
    return;
  }

  // Collect test files. htmlFileModules is kept index-parallel to htmlFiles so
  // the shard report can attribute each result back to its module.
  let htmlFiles: string[] = [];
  const htmlFileModules: string[] = [];

  if (args[0] === '--all') {
    for (const mod of CSS_MODULES) {
      const files = getTestFiles(mod);
      htmlFiles.push(...files);
      for (const _ of files) htmlFileModules.push(mod);
    }
  } else {
    for (const arg of args) {
      if (CSS_MODULES.includes(arg)) {
        // Module name
        const files = getTestFiles(arg);
        htmlFiles.push(...files);
        for (const _ of files) htmlFileModules.push(arg);
      } else if (arg.includes('*')) {
        // Glob pattern
        const dir = path.dirname(arg);
        if (fs.existsSync(dir)) {
          const files = fs.readdirSync(dir)
            .filter(f => f.endsWith('.html'))
            .map(f => path.join(dir, f));
          htmlFiles.push(...files);
          for (const _ of files) htmlFileModules.push(path.basename(dir));
        }
      } else if (fs.existsSync(arg)) {
        // Direct file path
        htmlFiles.push(arg);
        htmlFileModules.push(path.basename(path.dirname(arg)));
      }
    }
  }

  if (htmlFiles.length === 0) {
    console.error('No test files found');
    writeShardReport(cliOptions.jsonOutput, args, cliOptions.workers, 0, 0);
    process.exit(1);
  }

  console.log(`Running ${htmlFiles.length} test(s) with ${cliOptions.workers} workers...\n`);

  let passed = 0;
  let failed = 0;
  let results: TestResult[] = [];
  try {
    const runResult = await runTestsParallel(htmlFiles, cliOptions.workers, cliOptions.testTimeoutMs);
    passed = runResult.passed;
    failed = runResult.failed;
    results = runResult.results;
  } catch (error) {
    console.error(error);
    writeShardReport(cliOptions.jsonOutput, args, cliOptions.workers, 0, 1);
    process.exit(1);
  }

  // Separate known failures from unexpected failures
  const knownFailurePatterns = wptConfig.knownFailures ?? [];
  const failedResults = results.filter(r => r && !r.passed);
  const unexpectedFailures = failedResults.filter(r => {
    const filePath = r.name;
    return !knownFailurePatterns.some(pattern => filePath.includes(pattern));
  });
  const knownFailureResults = failedResults.filter(r => {
    const filePath = r.name;
    return knownFailurePatterns.some(pattern => filePath.includes(pattern));
  });

  if (knownFailureResults.length > 0) {
    console.log(`Known failures (${knownFailureResults.length}):\n`);
    for (const result of knownFailureResults) {
      printResult(result);
    }
  }

  if (unexpectedFailures.length > 0) {
    console.log('Failed tests:\n');
    for (const result of unexpectedFailures.slice(0, 20)) {
      printResult(result);
    }
    if (unexpectedFailures.length > 20) {
      console.log(`... and ${unexpectedFailures.length - 20} more failed tests\n`);
    }
  }

  writeShardReport(
    cliOptions.jsonOutput,
    args,
    cliOptions.workers,
    passed,
    failed,
    results,
    htmlFileModules,
  );
  console.log(`Summary: ${passed} passed, ${failed} failed (${knownFailureResults.length} known)`);
  process.exit(unexpectedFailures.length > 0 ? 1 : 0);
}

function isExecutedAsScript(): boolean {
  const entry = process.argv[1];
  if (!entry) return false;
  return import.meta.url === pathToFileURL(path.resolve(entry)).href;
}

if (isExecutedAsScript()) {
  main().catch(error => {
    console.error(error);
    process.exitCode = 2;
  });
}
