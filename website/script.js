document.querySelectorAll(".faq-toggle").forEach((btn) => {
  btn.addEventListener("click", () => {
    const item = btn.closest(".faq-item");
    if (!item) return;
    const open = item.classList.toggle("open");
    btn.setAttribute("aria-expanded", open ? "true" : "false");
  });
});

const search = document.getElementById("help-search");
 if (search) {
  search.addEventListener("input", () => {
    const q = search.value.trim().toLowerCase();
    document.querySelectorAll(".searchable").forEach((card) => {
      card.hidden = q.length > 0 && !card.textContent.toLowerCase().includes(q);
    });
  });
}

document.querySelectorAll("[data-toggle-password]").forEach((btn) => {
  btn.addEventListener("click", () => {
    const input = btn.parentElement && btn.parentElement.querySelector("input");
    if (!input) return;
    const show = input.type === "password";
    input.type = show ? "text" : "password";
    btn.setAttribute("aria-label", show ? "Hide password" : "Show password");
  });
});

const authForm = document.getElementById("auth-form");
if (authForm) {
  authForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const note = document.getElementById("auth-note");
    const password = authForm.querySelector('input[name="password"]');
    const confirm = authForm.querySelector('input[name="confirm"]');
    if (password && confirm && password.value !== confirm.value) {
      if (note) {
        note.textContent = "Passwords do not match.";
        note.classList.add("show");
      }
      return;
    }
    if (note) note.classList.add("show");
  });
}

const contactForm = document.getElementById("contact-form");
if (contactForm) {
  contactForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const note = document.getElementById("contact-note");
    if (note) note.classList.add("show");
    contactForm.reset();
  });
}
