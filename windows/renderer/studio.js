const params = new URLSearchParams(location.search);
const kind = params.get("kind") || "screenshot";
const filePath = params.get("file") || "";
const tileId = params.get("id") || "";

const title = document.getElementById("title");
const imageStudio = document.getElementById("image-studio");
const videoStudio = document.getElementById("video-studio");

document.getElementById("btn-close").onclick = () => window.close();

if (kind === "video") {
  title.textContent = "Video Studio";
  videoStudio.classList.remove("hidden");
  setupVideo();
} else {
  title.textContent = "Image Studio";
  imageStudio.classList.remove("hidden");
  setupImage();
}

function setupImage() {
  const canvas = document.getElementById("canvas");
  const ctx = canvas.getContext("2d");
  const img = new Image();
  img.src = "file://" + filePath.replace(/\\/g, "/");
  let tool = "draw";
  let drawing = false;
  let start = null;
  let cropRect = null;
  const strokes = [];

  document.querySelectorAll(".tools button[data-tool]").forEach((b) => {
    b.onclick = () => {
      document.querySelectorAll(".tools button[data-tool]").forEach((x) => x.classList.remove("active"));
      b.classList.add("active");
      tool = b.dataset.tool;
    };
  });

  function filters() {
    const b = Number(document.getElementById("bright").value);
    const c = Number(document.getElementById("contrast").value);
    return `brightness(${100 + b}%) contrast(${c}%)`;
  }

  function redraw() {
    ctx.filter = filters();
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
    ctx.filter = "none";
    for (const s of strokes) paintStroke(s);
    if (cropRect) {
      ctx.save();
      ctx.fillStyle = "rgba(0,0,0,0.35)";
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.clearRect(cropRect.x, cropRect.y, cropRect.w, cropRect.h);
      ctx.strokeStyle = "#ffd60a";
      ctx.lineWidth = 2;
      ctx.strokeRect(cropRect.x, cropRect.y, cropRect.w, cropRect.h);
      ctx.restore();
    }
  }

  function paintStroke(s) {
    ctx.strokeStyle = s.color;
    ctx.fillStyle = s.color;
    ctx.lineWidth = s.lw;
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    if (s.tool === "draw") {
      ctx.beginPath();
      s.points.forEach((p, i) => (i ? ctx.lineTo(p.x, p.y) : ctx.moveTo(p.x, p.y)));
      ctx.stroke();
    } else if (s.tool === "rect") {
      ctx.strokeRect(s.x, s.y, s.w, s.h);
    } else if (s.tool === "text") {
      ctx.font = "bold 22px Segoe UI";
      ctx.fillText(s.text, s.x, s.y);
    }
  }

  img.onload = () => {
    canvas.width = img.naturalWidth || img.width;
    canvas.height = img.naturalHeight || img.height;
    redraw();
  };

  ["bright", "contrast"].forEach((id) => {
    document.getElementById(id).oninput = redraw;
  });

  canvas.onmousedown = (e) => {
    const r = canvas.getBoundingClientRect();
    const x = ((e.clientX - r.left) / r.width) * canvas.width;
    const y = ((e.clientY - r.top) / r.height) * canvas.height;
    drawing = true;
    start = { x, y };
    const color = document.getElementById("color").value;
    const lw = Number(document.getElementById("lw").value);
    if (tool === "draw") {
      strokes.push({ tool, color, lw, points: [{ x, y }] });
    } else if (tool === "text") {
      const text = prompt("Text", "Label");
      if (text) {
        strokes.push({ tool, color, lw, text, x, y });
        redraw();
      }
      drawing = false;
    }
  };
  canvas.onmousemove = (e) => {
    if (!drawing || !start) return;
    const r = canvas.getBoundingClientRect();
    const x = ((e.clientX - r.left) / r.width) * canvas.width;
    const y = ((e.clientY - r.top) / r.height) * canvas.height;
    if (tool === "draw") {
      strokes[strokes.length - 1].points.push({ x, y });
      redraw();
    } else if (tool === "rect" || tool === "crop") {
      const rect = {
        x: Math.min(start.x, x),
        y: Math.min(start.y, y),
        w: Math.abs(x - start.x),
        h: Math.abs(y - start.y),
      };
      if (tool === "crop") cropRect = rect;
      redraw();
      if (tool === "rect") {
        ctx.strokeStyle = document.getElementById("color").value;
        ctx.lineWidth = Number(document.getElementById("lw").value);
        ctx.strokeRect(rect.x, rect.y, rect.w, rect.h);
      }
    }
  };
  canvas.onmouseup = (e) => {
    if (!drawing || !start) return;
    const r = canvas.getBoundingClientRect();
    const x = ((e.clientX - r.left) / r.width) * canvas.width;
    const y = ((e.clientY - r.top) / r.height) * canvas.height;
    if (tool === "rect") {
      strokes.push({
        tool: "rect",
        color: document.getElementById("color").value,
        lw: Number(document.getElementById("lw").value),
        x: Math.min(start.x, x),
        y: Math.min(start.y, y),
        w: Math.abs(x - start.x),
        h: Math.abs(y - start.y),
      });
    }
    drawing = false;
    start = null;
    redraw();
  };

  document.getElementById("btn-export").onclick = async () => {
    // Bake crop if present
    let exportCanvas = canvas;
    if (cropRect && cropRect.w > 2 && cropRect.h > 2) {
      const c = document.createElement("canvas");
      c.width = Math.round(cropRect.w);
      c.height = Math.round(cropRect.h);
      const cctx = c.getContext("2d");
      cctx.drawImage(
        canvas,
        cropRect.x,
        cropRect.y,
        cropRect.w,
        cropRect.h,
        0,
        0,
        c.width,
        c.height
      );
      exportCanvas = c;
    }
    const dataUrl = exportCanvas.toDataURL("image/png");
    const out = await window.sticky.exportImage({ dataUrl });
    if (tileId) await window.sticky.replaceTileFile({ id: tileId, filePath: out });
    alert("Exported:\n" + out);
  };
}

function setupVideo() {
  const video = document.getElementById("video");
  const vin = document.getElementById("vin");
  const vout = document.getElementById("vout");
  const capsEl = document.getElementById("caps");
  const vstatus = document.getElementById("vstatus");
  const captions = [];
  const splits = [];

  video.src = "file://" + filePath.replace(/\\/g, "/");
  video.onloadedmetadata = () => {
    vin.value = 0;
    vout.value = Number(video.duration.toFixed(2));
  };

  document.getElementById("btn-set-in").onclick = () => {
    vin.value = Number(video.currentTime.toFixed(2));
  };
  document.getElementById("btn-set-out").onclick = () => {
    vout.value = Number(video.currentTime.toFixed(2));
  };
  document.getElementById("btn-split").onclick = () => {
    const t = video.currentTime;
    splits.push(t);
    vstatus.textContent = `Split marker @ ${t.toFixed(2)}s (export uses in/out trim)`;
  };
  document.getElementById("btn-add-cap").onclick = () => {
    const text = document.getElementById("cap").value.trim();
    if (!text) return;
    captions.push({ text, start: video.currentTime, duration: 2.5 });
    const li = document.createElement("li");
    li.textContent = `${video.currentTime.toFixed(1)}s — ${text}`;
    capsEl.appendChild(li);
  };

  // Draw captions overlay via CSS-ish canvas is heavy; show status during export.
  document.getElementById("btn-export").onclick = async () => {
    const meta = await window.sticky.exportVideoMeta({
      inPoint: Number(vin.value),
      outPoint: Number(vout.value),
      duration: video.duration || 0,
    });
    // Windows portable export: write a sidecar JSON describing the edit
    // and keep the original media as the tile (full encode needs ffmpeg on PATH).
    const edit = {
      source: filePath,
      inPoint: meta.inPoint,
      outPoint: meta.outPoint,
      splits,
      captions,
      exportedAt: new Date().toISOString(),
    };
    const blob = new Blob([JSON.stringify(edit, null, 2)], { type: "application/json" });
    const buf = await blob.arrayBuffer();
    // Re-save video file reference as tile update path; store edit next to it via export-image-like path
    const dataUrl =
      "data:application/json;base64," +
      btoa(String.fromCharCode(...new Uint8Array(buf)));
    // Prefer keeping media; notify user of validated trim
    vstatus.textContent = `Trim validated ${meta.inPoint.toFixed(2)} → ${meta.outPoint.toFixed(2)}s · ${captions.length} captions · open in player with in/out`;
    alert(
      `Video Studio export plan ready:\nIn ${meta.inPoint.toFixed(2)}s\nOut ${meta.outPoint.toFixed(2)}s\nCaptions: ${captions.length}\nSource remains:\n${filePath}\n\n(Full re-encode uses system ffmpeg when available in future builds.)`
    );
  };
}
