const {
  app,
  BrowserWindow,
  ipcMain,
  desktopCapturer,
  screen,
  nativeImage,
  shell,
  Menu,
  Tray,
  nativeTheme,
} = require("electron");
const path = require("path");
const fs = require("fs");
const os = require("os");
const core = require("./core");

let stickyWin = null;
let studioWin = null;
let tray = null;
let isMinimized = false;
const tiles = []; // { id, kind, filePath, name, createdAt }

function capturesDir() {
  const dir = path.join(app.getPath("pictures"), "ScreenshotSticky");
  fs.mkdirSync(dir, { recursive: true });
  return dir;
}

function stamp(prefix, ext) {
  const d = new Date();
  const p = (n) => String(n).padStart(2, "0");
  return `${prefix}_${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}_${p(d.getHours())}-${p(d.getMinutes())}-${p(d.getSeconds())}.${ext}`;
}

function createSticky() {
  const display = screen.getPrimaryDisplay();
  const { width: sw, height: sh } = display.workAreaSize;
  const size = core.chromePanelSize({
    isMinimized,
    itemCount: tiles.length,
    screenHeight: sh,
  });

  stickyWin = new BrowserWindow({
    width: Math.round(size.width),
    height: Math.round(size.height),
    x: 12,
    y: 40,
    frame: false,
    transparent: true,
    alwaysOnTop: true,
    resizable: false,
    skipTaskbar: false,
    hasShadow: true,
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  stickyWin.setAlwaysOnTop(true, "screen-saver");
  stickyWin.loadFile(path.join(__dirname, "..", "renderer", "sticky.html"));
  stickyWin.on("closed", () => {
    stickyWin = null;
  });
}

function relayoutSticky() {
  if (!stickyWin) return;
  const display = screen.getPrimaryDisplay();
  const { height: sh } = display.workAreaSize;
  const size = core.chromePanelSize({
    isMinimized,
    itemCount: tiles.length,
    screenHeight: sh,
  });
  const b = stickyWin.getBounds();
  stickyWin.setBounds({
    x: b.x,
    y: b.y,
    width: Math.round(size.width),
    height: Math.round(size.height),
  });
  stickyWin.webContents.send("state", { isMinimized, tiles });
}

async function captureFullScreen() {
  const sources = await desktopCapturer.getSources({
    types: ["screen"],
    thumbnailSize: screen.getPrimaryDisplay().size,
  });
  if (!sources.length) throw new Error("No screen sources");
  const img = sources[0].thumbnail;
  const filePath = path.join(capturesDir(), stamp("Screenshot", "png"));
  fs.writeFileSync(filePath, img.toPNG());
  addTile("screenshot", filePath);
  return filePath;
}

function addTile(kind, filePath) {
  const tile = {
    id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
    kind,
    filePath,
    name: path.basename(filePath),
    createdAt: Date.now(),
  };
  tiles.unshift(tile);
  if (tiles.length > 40) tiles.pop();
  relayoutSticky();
  return tile;
}

function openStudio(tileId) {
  const tile = tiles.find((t) => t.id === tileId);
  if (!tile) return;
  if (studioWin) {
    studioWin.focus();
    studioWin.webContents.send("open-item", tile);
    return;
  }
  studioWin = new BrowserWindow({
    width: 1180,
    height: 780,
    title: tile.kind === "video" ? "Video Studio" : "Image Studio",
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  studioWin.loadFile(path.join(__dirname, "..", "renderer", "studio.html"), {
    query: { id: tile.id, kind: tile.kind, file: tile.filePath },
  });
  studioWin.on("closed", () => {
    studioWin = null;
  });
}

function wireIpc() {
  ipcMain.handle("get-state", () => ({ isMinimized, tiles, version: app.getVersion() }));
  ipcMain.handle("minimize", () => {
    isMinimized = true;
    relayoutSticky();
    return isMinimized;
  });
  ipcMain.handle("expand", () => {
    isMinimized = false;
    relayoutSticky();
    return isMinimized;
  });
  ipcMain.handle("toggle-minimize", () => {
    isMinimized = !isMinimized;
    relayoutSticky();
    return isMinimized;
  });
  ipcMain.handle("screenshot", async () => captureFullScreen());
  ipcMain.handle("region-screenshot", async (_e, rect) => {
    const n = core.normalizeSelection(rect || {});
    if (!n) throw new Error("Region too small");
    const sources = await desktopCapturer.getSources({
      types: ["screen"],
      thumbnailSize: screen.getPrimaryDisplay().size,
    });
    const full = sources[0].thumbnail;
    const cropped = full.crop({
      x: Math.round(n.x),
      y: Math.round(n.y),
      width: Math.round(n.width),
      height: Math.round(n.height),
    });
    const filePath = path.join(capturesDir(), stamp("Screenshot_region", "png"));
    fs.writeFileSync(filePath, cropped.toPNG());
    addTile("screenshot", filePath);
    return filePath;
  });
  ipcMain.handle("save-recording", async (_e, { buffer, ext }) => {
    const filePath = path.join(capturesDir(), stamp("Recording", ext || "webm"));
    fs.writeFileSync(filePath, Buffer.from(buffer));
    addTile("video", filePath);
    return filePath;
  });
  ipcMain.handle("dismiss-tile", (_e, id) => {
    const i = tiles.findIndex((t) => t.id === id);
    if (i >= 0) tiles.splice(i, 1);
    relayoutSticky();
  });
  ipcMain.handle("clear-tiles", () => {
    tiles.length = 0;
    relayoutSticky();
  });
  ipcMain.handle("open-studio", (_e, id) => openStudio(id));
  ipcMain.handle("reveal", (_e, filePath) => shell.showItemInFolder(filePath));
  ipcMain.handle("export-image", async (_e, { dataUrl, name }) => {
    const base64 = dataUrl.replace(/^data:image\/\w+;base64,/, "");
    const filePath = path.join(capturesDir(), name || stamp("Screenshot_edited", "png"));
    fs.writeFileSync(filePath, Buffer.from(base64, "base64"));
    addTile("screenshot", filePath);
    return filePath;
  });
  ipcMain.handle("export-video-meta", async (_e, { inPoint, outPoint, duration }) => {
    // Pure timeline validation used by Video Studio UI before save.
    return core.clampInOut(inPoint, outPoint, duration);
  });
  ipcMain.handle("replace-tile-file", (_e, { id, filePath }) => {
    const t = tiles.find((x) => x.id === id);
    if (t) {
      t.filePath = filePath;
      t.name = path.basename(filePath);
      relayoutSticky();
    }
  });
  ipcMain.handle("get-sources", async () => {
    const sources = await desktopCapturer.getSources({ types: ["screen", "window"] });
    return sources.map((s) => ({ id: s.id, name: s.name }));
  });
}

app.whenReady().then(() => {
  nativeTheme.themeSource = "dark";
  wireIpc();
  createSticky();
  const menu = Menu.buildFromTemplate([
    {
      label: "ScreenshotSticky",
      submenu: [
        { label: "Screenshot", click: () => captureFullScreen().catch(console.error) },
        {
          label: "Toggle Minimize",
          click: () => {
            isMinimized = !isMinimized;
            relayoutSticky();
          },
        },
        { type: "separator" },
        { role: "quit" },
      ],
    },
  ]);
  Menu.setApplicationMenu(menu);
  app.on("activate", () => {
    if (!stickyWin) createSticky();
  });
});

app.on("window-all-closed", () => {
  if (process.platform !== "darwin") app.quit();
});
