const pill = document.getElementById("pill");
const strip = document.getElementById("strip");
const tilesEl = document.getElementById("tiles");
const statusEl = document.getElementById("status");
const pillCount = document.getElementById("pill-count");
const recBtn = document.getElementById("btn-rec");

let recording = false;
let mediaRecorder = null;
let recordedChunks = [];

function setStatus(msg) {
  statusEl.textContent = msg || "";
}

function render(state) {
  const minimized = !!state.isMinimized;
  pill.classList.toggle("hidden", !minimized);
  strip.classList.toggle("hidden", minimized);
  const count = (state.tiles || []).length;
  if (count > 0) {
    pillCount.textContent = String(count);
    pillCount.classList.remove("hidden");
  } else {
    pillCount.classList.add("hidden");
  }
  tilesEl.innerHTML = "";
  (state.tiles || []).forEach((t) => {
    const el = document.createElement("div");
    el.className = "tile";
    el.title = "Double-click to open studio";
    const media =
      t.kind === "video"
        ? `<video src="file://${t.filePath.replace(/\\/g, "/")}" muted></video>`
        : `<img src="file://${t.filePath.replace(/\\/g, "/")}" alt="" />`;
    el.innerHTML = `${media}<div class="meta">${t.name}</div><button class="x" data-id="${t.id}">×</button>`;
    el.addEventListener("dblclick", () => window.sticky.openStudio(t.id));
    el.querySelector(".x").addEventListener("click", (e) => {
      e.stopPropagation();
      window.sticky.dismissTile(t.id);
    });
    tilesEl.appendChild(el);
  });
}

async function refresh() {
  const state = await window.sticky.getState();
  render(state);
}

window.sticky.onState(render);

document.getElementById("btn-min").onclick = () => window.sticky.minimize();
pill.onclick = () => window.sticky.expand();
document.getElementById("btn-clear").onclick = () => window.sticky.clearTiles();
document.getElementById("btn-shot").onclick = async () => {
  try {
    setStatus("Capturing…");
    await window.sticky.screenshot();
    setStatus("Screenshot saved");
  } catch (e) {
    setStatus(e.message || String(e));
  }
};

async function startRecording(region) {
  if (recording) return;
  const sources = await window.sticky.getSources();
  const screen = sources.find((s) => s.name.toLowerCase().includes("screen")) || sources[0];
  if (!screen) throw new Error("No capture source");
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: false,
    video: {
      mandatory: {
        chromeMediaSource: "desktop",
        chromeMediaSourceId: screen.id,
      },
    },
  });
  recordedChunks = [];
  mediaRecorder = new MediaRecorder(stream, { mimeType: "video/webm;codecs=vp9" });
  mediaRecorder.ondataavailable = (e) => {
    if (e.data && e.data.size) recordedChunks.push(e.data);
  };
  mediaRecorder.onstop = async () => {
    stream.getTracks().forEach((t) => t.stop());
    const blob = new Blob(recordedChunks, { type: "video/webm" });
    const buf = await blob.arrayBuffer();
    await window.sticky.saveRecording({ buffer: buf, ext: "webm" });
    setStatus("Recording saved");
    recording = false;
    recBtn.textContent = "Record";
    recBtn.classList.remove("danger");
  };
  mediaRecorder.start(200);
  recording = true;
  recBtn.textContent = "Stop";
  recBtn.classList.add("danger");
  setStatus(region ? "Recording region…" : "Recording…");
}

function stopRecording() {
  if (mediaRecorder && recording) mediaRecorder.stop();
}

recBtn.onclick = async () => {
  try {
    if (recording) stopRecording();
    else await startRecording(false);
  } catch (e) {
    setStatus(e.message || String(e));
  }
};

// Region selection overlay (within sticky window — for full-screen region use primary display coords approx)
const overlay = document.getElementById("region-overlay");
const box = document.getElementById("region-box");
let drag = null;
let regionMode = "shot";

function beginRegion(mode) {
  regionMode = mode;
  overlay.classList.remove("hidden");
  box.style.display = "none";
  drag = null;
}

function endRegion() {
  overlay.classList.add("hidden");
  box.style.display = "none";
  drag = null;
}

document.getElementById("btn-region").onclick = () => beginRegion("shot");
document.getElementById("btn-rec-region").onclick = () => beginRegion("rec");

overlay.addEventListener("mousedown", (e) => {
  drag = { x: e.clientX, y: e.clientY };
  box.style.display = "block";
  box.style.left = drag.x + "px";
  box.style.top = drag.y + "px";
  box.style.width = "0px";
  box.style.height = "0px";
});
overlay.addEventListener("mousemove", (e) => {
  if (!drag) return;
  const x = Math.min(drag.x, e.clientX);
  const y = Math.min(drag.y, e.clientY);
  const w = Math.abs(e.clientX - drag.x);
  const h = Math.abs(e.clientY - drag.y);
  box.style.left = x + "px";
  box.style.top = y + "px";
  box.style.width = w + "px";
  box.style.height = h + "px";
});
overlay.addEventListener("mouseup", async (e) => {
  if (!drag) return;
  const rect = {
    x: Math.min(drag.x, e.clientX),
    y: Math.min(drag.y, e.clientY),
    width: Math.abs(e.clientX - drag.x),
    height: Math.abs(e.clientY - drag.y),
  };
  endRegion();
  try {
    if (regionMode === "shot") {
      setStatus("Region capture…");
      // Expand rect to screen coordinates (sticky is near top-left)
      const win = { x: window.screenX, y: window.screenY };
      await window.sticky.regionScreenshot({
        x: rect.x + win.x,
        y: rect.y + win.y,
        width: rect.width,
        height: rect.height,
      });
      setStatus("Region saved");
    } else {
      await startRecording(true);
    }
  } catch (err) {
    setStatus(err.message || String(err));
  }
});

window.addEventListener("keydown", (e) => {
  if (e.key === "Escape") endRegion();
});

refresh();
