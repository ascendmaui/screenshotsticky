document.querySelectorAll(".faq-toggle").forEach((btn) => {
  btn.addEventListener("click", () => {
    const item = btn.closest(".faq-item");
    if (item) item.classList.toggle("open");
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
    input.type = input.type === "password" ? "text" : "password";
  });
});

const authForm = document.getElementById("auth-form");
if (authForm) {
  authForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const note = document.getElementById("auth-note");
    if (note) note.classList.add("show");
  });
}

const contactForm = document.getElementById("contact-form");
if (contactForm) {
  contactForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const note = document.getElementById("contact-note");
    if (note) note.classList.add("show");
  });
}
