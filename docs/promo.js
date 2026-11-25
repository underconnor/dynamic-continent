const languageKey = "dynamic-continent-language";
const indexPage = document.querySelector(".locale-entry");
const languageLinks = document.querySelectorAll("[data-language]");

if (indexPage) {
  let savedLanguage;
  try {
    savedLanguage = localStorage.getItem(languageKey);
  } catch {
    // Language links still work when storage is restricted.
  }
  const supportedLanguages = ["ko", "en"];
  const browserLanguages = navigator.languages?.length ? navigator.languages : [navigator.language];
  const browserLanguage = browserLanguages
    .map((language) => language?.toLowerCase().split("-")[0])
    .find((language) => supportedLanguages.includes(language));
  const language = supportedLanguages.includes(savedLanguage) ? savedLanguage : browserLanguage || "en";
  window.location.replace(`promo-${language}.html${window.location.search}${window.location.hash}`);
}

for (const link of languageLinks) {
  link.addEventListener("click", () => {
    try {
      localStorage.setItem(languageKey, link.dataset.language);
    } catch {
      // The explicit language URL also works without storage.
    }
    if (window.location.hash && !link.hasAttribute("data-clear-fragment")) {
      const url = new URL(link.href);
      url.hash = window.location.hash;
      link.href = url.href;
    }
  });
}

const video = document.querySelector("[data-motion]");
const motionButton = document.querySelector(".motion-control");

if (video && motionButton) {
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const motionLabel = motionButton.querySelector(".motion-label");

  function updateMotionButton(playing) {
    motionButton.dataset.playing = String(playing);
    motionLabel.textContent = playing ? motionButton.dataset.pause : motionButton.dataset.play;
  }

  function startMotion() {
    if (!video.getAttribute("src")) {
      video.src = video.dataset.motion;
    }
    video.play().catch(() => updateMotionButton(false));
  }

  function stopMotion() {
    video.pause();
    updateMotionButton(false);
  }

  for (const event of ["playing", "play", "pause", "ended", "error"]) {
    video.addEventListener(event, () => updateMotionButton(!video.paused && !video.ended && !video.error));
  }

  motionButton.addEventListener("click", () => {
    if (video.paused) {
      startMotion();
    } else {
      stopMotion();
    }
  });

  reduceMotion.addEventListener("change", (event) => {
    video.autoplay = !event.matches;
    if (event.matches) {
      stopMotion();
    }
  });

  motionButton.hidden = false;
  video.defaultMuted = true;
  video.muted = true;
  video.autoplay = !reduceMotion.matches;
  if (!reduceMotion.matches) {
    startMotion();
  }
}
