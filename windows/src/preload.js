const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("sticky", {
  getState: () => ipcRenderer.invoke("get-state"),
  minimize: () => ipcRenderer.invoke("minimize"),
  expand: () => ipcRenderer.invoke("expand"),
  toggleMinimize: () => ipcRenderer.invoke("toggle-minimize"),
  screenshot: () => ipcRenderer.invoke("screenshot"),
  regionScreenshot: (rect) => ipcRenderer.invoke("region-screenshot", rect),
  saveRecording: (payload) => ipcRenderer.invoke("save-recording", payload),
  dismissTile: (id) => ipcRenderer.invoke("dismiss-tile", id),
  clearTiles: () => ipcRenderer.invoke("clear-tiles"),
  openStudio: (id) => ipcRenderer.invoke("open-studio", id),
  reveal: (filePath) => ipcRenderer.invoke("reveal", filePath),
  exportImage: (payload) => ipcRenderer.invoke("export-image", payload),
  exportVideoMeta: (payload) => ipcRenderer.invoke("export-video-meta", payload),
  replaceTileFile: (payload) => ipcRenderer.invoke("replace-tile-file", payload),
  getSources: () => ipcRenderer.invoke("get-sources"),
  onState: (cb) => {
    const handler = (_e, state) => cb(state);
    ipcRenderer.on("state", handler);
    return () => ipcRenderer.removeListener("state", handler);
  },
});
