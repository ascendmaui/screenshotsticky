(function () {
  const params = new URLSearchParams(window.location.search);
  const ref = (params.get("ref") || "").trim();
  if (ref) {
    document.cookie = `ss_ref=${encodeURIComponent(ref)}; Max-Age=${60 * 60 * 24 * 60}; Path=/; SameSite=Lax`;
    try { localStorage.setItem("ss_ref", ref); } catch {}
  }
  window.ScreenshotStickyRef = {
    read() {
      const match = document.cookie.match(/(?:^|;\s*)ss_ref=([^;]+)/);
      if (match) return decodeURIComponent(match[1]);
      try { return localStorage.getItem("ss_ref") || ""; } catch { return ""; }
    },
  };
})();
