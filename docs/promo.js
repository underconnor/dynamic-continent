const languageKey = "dynamic-continent-language";
const indexPage = document.querySelector(".locale-entry");
const languageLinks = document.querySelectorAll("[data-language]");
const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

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
  });
}

const story = document.querySelector(".story");
if (story) {
  const stage = story.querySelector(".feature-stage");
  const island = story.querySelector("#demo-island");
  const shelf = story.querySelector("#demo-shelf");
  const boards = shelf.querySelector(".shelf-boards");
  const details = shelf.querySelector(".shelf-details");
  const back = details.querySelector(".shelf-back");
  const tabs = [...shelf.querySelectorAll('[role="tab"]')];
  const steps = [...story.querySelectorAll(".story-steps .scene")];
  const sceneLinks = [...story.querySelectorAll(".scene-nav a")];
  const featureAnchors = [...steps, ...document.querySelectorAll("#demo, #media, #release")];
  const intro = story.querySelector(".stage-intro");
  const copy = story.querySelector(".stage-scene-copy");
  const guide = story.querySelector(".story-steps .scene-guide");
  const guideStep = guide.closest(".scene");
  // The original supplies reading and tab order. This copy serves pointer input on the stage.
  const stageGuide = guide.cloneNode(true);
  stageGuide.hidden = true;
  stageGuide.tabIndex = -1;
  stageGuide.setAttribute("aria-hidden", "true");
  stageGuide.addEventListener("mousedown", (event) => event.preventDefault());
  copy.after(stageGuide);
  guide.addEventListener("focus", () => {
    if (stage.dataset.scene !== guideStep.id) guideStep.scrollIntoView();
  });
  let selectedTab = 0;
  let activeStep = -1;
  let openSource = "";
  let openTimer;
  let closeTimer;
  let frame;
  let previewedOnScroll = false;
  let lastScrollY = 0;
  let copyAnimation;

  function showShelf(open, source = "") {
    clearTimeout(openTimer);
    clearTimeout(closeTimer);
    if (!open && shelf.contains(document.activeElement)) island.focus({ preventScroll: true });
    openSource = open ? source : "";
    island.setAttribute("aria-expanded", String(open));
    shelf.setAttribute("aria-hidden", String(!open));
    shelf.inert = !open;
    shelf.classList.toggle("is-open", open);
  }

  function showTabs(index) {
    boards.hidden = false;
    details.hidden = true;
    selectedTab = index;
    tabs.forEach((tab, i) => {
      const selected = i === index;
      tab.setAttribute("aria-selected", String(selected));
      tab.tabIndex = selected ? 0 : -1;
      document.getElementById(tab.getAttribute("aria-controls")).hidden = !selected;
    });
  }

  tabs.forEach((tab, i) => {
    tab.addEventListener("click", () => showTabs(i));
    tab.addEventListener("keydown", (event) => {
      const destinations = {
        ArrowLeft: (i + tabs.length - 1) % tabs.length,
        ArrowRight: (i + 1) % tabs.length,
        Home: 0,
        End: tabs.length - 1,
      };
      const index = destinations[event.key];
      if (typeof index !== "number") return;
      event.preventDefault();
      showTabs(index);
      tabs[index].focus({ preventScroll: true });
    });
  });

  back.addEventListener("click", () => {
    showTabs(selectedTab);
    tabs[selectedTab].focus({ preventScroll: true });
  });
  island.addEventListener("click", () => {
    if (openSource === "hover") return;
    showShelf(!openSource, "activation");
  });
  island.addEventListener("pointerenter", (event) => {
    if (event.pointerType !== "mouse" && event.pointerType !== "pen") return;
    clearTimeout(closeTimer);
    if (!openSource) openTimer = setTimeout(() => showShelf(true, "hover"), 80);
  });
  shelf.addEventListener("pointerenter", () => clearTimeout(closeTimer));
  function leaveShelf(event) {
    clearTimeout(openTimer);
    if (openSource !== "hover" || island.contains(event.relatedTarget) || shelf.contains(event.relatedTarget)) return;
    clearTimeout(closeTimer);
    closeTimer = setTimeout(() => {
      if (!shelf.contains(document.activeElement) || !document.activeElement.matches(":focus-visible")) showShelf(false);
    }, 320);
  }
  island.addEventListener("pointerleave", leaveShelf);
  shelf.addEventListener("pointerleave", leaveShelf);
  document.addEventListener("keydown", (event) => {
    if (event.key !== "Escape" || !openSource) return;
    showShelf(false);
  });

  function showDetail() {
    const previouslyFocused = shelf.contains(document.activeElement);
    boards.hidden = true;
    details.hidden = false;
    if (previouslyFocused) back.focus({ preventScroll: true });
  }

  function showStep(index) {
    const step = steps[index];
    activeStep = index;
    stage.dataset.scene = step.id;
    sceneLinks.forEach((link, i) => {
      if (i === index) link.setAttribute("aria-current", "location");
      else link.removeAttribute("aria-current");
    });

    intro.classList.toggle("visually-hidden", index !== 0);
    copy.hidden = index === 0;
    stageGuide.hidden = step !== guideStep;
    if (index === 0) {
      const previouslyFocused = shelf.contains(document.activeElement);
      showTabs(selectedTab);
      if (previouslyFocused) tabs[selectedTab].focus({ preventScroll: true });
    } else {
      const image = step.querySelector("figure").cloneNode(true);
      image.className = "shelf-detail";
      image.setAttribute("aria-hidden", "true");
      image.inert = true;
      image.querySelector("img").loading = "eager";
      details.querySelector("figure")?.remove();
      details.prepend(image);
      showDetail();
      const sceneCopy = step.querySelector(".scene-copy").cloneNode(true);
      sceneCopy.querySelector("h2").removeAttribute("id");
      sceneCopy.querySelector(".scene-guide")?.remove();
      copy.replaceChildren(sceneCopy);
    }
    if (index > 0) {
      copyAnimation?.cancel();
      if (!reduceMotion.matches) {
        copyAnimation = copy.animate(
          [{ opacity: .5, transform: "translateY(8px)" }, { opacity: 1, transform: "none" }],
          { duration: 195, easing: "ease-out" }
        );
      }
      showShelf(true, "scroll");
    }
  }

  function syncScroll() {
    frame = undefined;
    const scrolled = window.scrollY !== lastScrollY;
    lastScrollY = window.scrollY;
    const waypoint = Math.min(window.innerHeight * .28, 190);
    let index = 0;
    for (let i = 1; i < steps.length; i += 1) {
      if (steps[i].getBoundingClientRect().top > waypoint) break;
      index = i;
    }
    if (index !== activeStep) showStep(index);
    else if (scrolled && index > 0 && details.hidden) showDetail();
    const isInStory = story.getBoundingClientRect().bottom > waypoint;
    const atTop = window.scrollY <= 5;
    if (atTop) {
      if (openSource === "scroll") showShelf(false);
    } else if (scrolled && isInStory) {
      const firstPreview = !previewedOnScroll;
      if (openSource === "hover" || (firstPreview && !openSource)) showShelf(true, "scroll");
      if (firstPreview) previewedOnScroll = true;
    }

    const section = [...featureAnchors].reverse().find((anchor) => anchor.getBoundingClientRect().top <= waypoint);
    const hash = atTop ? "" : `#${section?.id || steps[index].id}`;
    for (const link of languageLinks) {
      link.href = `promo-${link.dataset.language}.html${window.location.search}${hash}`;
    }
  }

  function scheduleScroll() {
    if (frame === undefined) frame = requestAnimationFrame(syncScroll);
  }
  story.querySelector(".island-static").hidden = true;
  island.hidden = false;
  if (location.hash) {
    const anchor = featureAnchors.find((item) => `#${item.id}` === location.hash);
    // The fallback and sticky layout assign different positions to the same anchors.
    if (anchor) anchor.scrollIntoView();
  }
  syncScroll();
  window.addEventListener("scroll", scheduleScroll, { passive: true });
  window.addEventListener("resize", scheduleScroll);
  reduceMotion.addEventListener("change", () => copyAnimation?.cancel());
}

const video = document.querySelector("[data-motion]");
const filmToggle = document.querySelector(".film-toggle");

if (video && filmToggle) {
  const film = video.closest(".film");
  let playbackChoice = null;
  let inView = false;

  function showPlaybackState() {
    const playing = !video.paused && !video.ended && !video.error;
    if (playing) film.classList.add("has-video");
    filmToggle.dataset.playing = String(playing);
    filmToggle.setAttribute("aria-label", playing ? filmToggle.dataset.pause : filmToggle.dataset.play);
  }

  function syncPlayback() {
    const wantsPlayback = playbackChoice ?? !reduceMotion.matches;
    if (!wantsPlayback || !inView || document.hidden) {
      video.pause();
      return;
    }
    if (!video.hasAttribute("src")) video.src = video.dataset.motion;
    if (video.paused) video.play().catch(showPlaybackState);
  }

  filmToggle.addEventListener("click", () => {
    playbackChoice = video.paused;
    syncPlayback();
  });
  reduceMotion.addEventListener("change", ({ matches }) => {
    if (matches) {
      playbackChoice = null;
      video.pause();
      film.classList.remove("has-video");
      video.removeAttribute("src");
      video.load();
      showPlaybackState();
    }
    syncPlayback();
  });

  document.addEventListener("visibilitychange", syncPlayback);
  for (const event of ["play", "pause", "ended", "error"]) video.addEventListener(event, showPlaybackState);
  video.muted = true;
  showPlaybackState();
  filmToggle.hidden = false;
  const observer = new IntersectionObserver(([entry]) => {
    inView = entry.isIntersecting && entry.intersectionRatio >= .26;
    syncPlayback();
  }, { threshold: [0, .26] });
  observer.observe(film);
}
