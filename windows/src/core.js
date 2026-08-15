/**
 * Pure product logic shared by Windows UI + tests
 * (mirrors ScreenshotStickyCore concepts on macOS).
 */

function normalizeSelection(rect, minimum = 8) {
  const x1 = Math.min(rect.x, rect.x + rect.width);
  const y1 = Math.min(rect.y, rect.y + rect.height);
  const w = Math.abs(rect.width);
  const h = Math.abs(rect.height);
  if (w < minimum || h < minimum) return null;
  return { x: x1, y: y1, width: w, height: h };
}

function chromePanelSize({ isMinimized, tileWidth = 180, itemCount = 0, maxVisible = 5, screenHeight = 900 }) {
  if (isMinimized) return { width: 168, height: 48 };
  const width = tileWidth + 44;
  const controlsH = 210;
  const cardH = tileWidth * 0.65 + 28 + 10;
  const visible = Math.min(Math.max(itemCount, 0), Math.max(maxVisible, 0));
  const tilesH = itemCount === 0 ? 60 : visible * cardH + 16;
  const height = Math.min(controlsH + tilesH, Math.max(screenHeight - 40, 120));
  return { width, height };
}

function clampInOut(inPoint, outPoint, duration) {
  const minClip = 0.05;
  const dur = Math.max(duration, minClip);
  let inn = Math.max(0, Math.min(inPoint, dur));
  let out = Math.max(0, Math.min(outPoint, dur));
  if (out < inn) [inn, out] = [out, inn];
  if (out - inn < minClip) {
    out = Math.min(dur, inn + minClip);
    if (out - inn < minClip) inn = Math.max(0, out - minClip);
  }
  return { inPoint: inn, outPoint: out };
}

function canSplit(inPoint, outPoint, localTime, margin = 0.1) {
  return localTime > inPoint + margin && localTime < outPoint - margin;
}

function splitClip(inPoint, outPoint, duration, localTime) {
  if (!canSplit(inPoint, outPoint, localTime)) return null;
  return {
    left: clampInOut(inPoint, localTime, duration),
    right: clampInOut(localTime, outPoint, duration),
  };
}

function compositionDuration(usable) {
  return usable.reduce((a, b) => a + Math.max(0, b), 0);
}

function cropRectFromCanvas(canvasCrop, canvasSize, imageSize) {
  if (!canvasSize.width || !canvasSize.height || !imageSize.width || !imageSize.height) return null;
  const c = normalizeSelection(canvasCrop, 1);
  if (!c) return null;
  const sx = imageSize.width / canvasSize.width;
  const sy = imageSize.height / canvasSize.height;
  return {
    x: c.x * sx,
    y: c.y * sy,
    width: c.width * sx,
    height: c.height * sy,
  };
}

module.exports = {
  normalizeSelection,
  chromePanelSize,
  clampInOut,
  canSplit,
  splitClip,
  compositionDuration,
  cropRectFromCanvas,
};
