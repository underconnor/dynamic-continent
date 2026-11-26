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

const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
const video = document.querySelector('[data-motion]');
const motionButton = document.querySelector('.motion-control');

if (video && motionButton) {
  const motionLabel = motionButton.querySelector('.motion-label');
  let requestedPlayback = !reduceMotion.matches;
  let inView = false;

  function showPlaybackState() {
    const playing = !video.paused && !video.ended && !video.error;
    motionButton.dataset.playing = String(playing);
    motionLabel.textContent = playing ? motionButton.dataset.pause : motionButton.dataset.play;
  }

  function syncPlayback() {
    if (!requestedPlayback || !inView || document.hidden) {
      video.pause();
      return;
    }
    if (!video.getAttribute('src')) video.src = video.dataset.motion;
    if (video.paused) video.play().catch(showPlaybackState);
  }

  const observer = new IntersectionObserver(([entry]) => {
    inView = entry.isIntersecting && entry.intersectionRatio >= .12;
    syncPlayback();
  }, { threshold: [0, .12] });
  observer.observe(video);
  document.addEventListener('visibilitychange', syncPlayback);
  motionButton.addEventListener('click', () => {
    requestedPlayback = video.paused;
    if (requestedPlayback && !inView) video.scrollIntoView({block: 'nearest'});
    syncPlayback();
  });
  reduceMotion.addEventListener('change', () => {
    if (reduceMotion.matches) {
      requestedPlayback = false;
      syncPlayback();
    }
  });
  for (const event of ['playing', 'play', 'pause', 'ended', 'error']) video.addEventListener(event, showPlaybackState);
  video.defaultMuted = true;
  video.muted = true;
  motionButton.hidden = false;
  const captionChoice = document.querySelector('[data-captions]');
  const track = video.textTracks[0];
  if (captionChoice && track) {
    captionChoice.closest('label').hidden = false;
    captionChoice.checked = track.mode === 'showing';
    captionChoice.addEventListener('change', () => { track.mode = captionChoice.checked ? 'showing' : 'disabled'; });
    video.textTracks.addEventListener('change', () => { captionChoice.checked = track.mode === 'showing'; });
  }
}

const story = document.querySelector('[data-story]');
if (story) {
  const wideScreen = window.matchMedia('(min-width: 900px) and (min-height: 570px)');
  const screen = story.querySelector('.story-screen');
  const chapters = [...story.querySelectorAll('[data-chapter]')];
  const links = [...story.querySelectorAll('[data-story-link]')];
  let screenImages = [];
  let frame = 0;
  let selected = -1;

  function syncChapter() {
    frame = 0;
    const bounds = chapters.map(chapter => chapter.getBoundingClientRect());
    // A tall display can fit two chapters above its midpoint after an anchor jump.
    const readingLine = Math.min(window.innerHeight / 2, ...bounds.map(rect => rect.height * .75));
    let index = 0;
    for (let i = 1; i < bounds.length; i++) {
      if (bounds[i].top > readingLine) break;
      index = i;
    }
    if (index === selected) return;
    selected = index;
    if (story.classList.contains('is-interactive')) {
      const next = screenImages[index];
      function showImage() {
        if (index === selected) screenImages.forEach((image, i) => image.classList.toggle('is-active', i === index));
      }
      if (next.complete && next.naturalWidth) showImage();
      else {
        next.loading = 'eager';
        next.addEventListener('load', showImage, {once: true});
      }
    }
    links.forEach(link => {
      if (link.dataset.storyLink === chapters[index].id) link.setAttribute('aria-current', 'location');
      else link.removeAttribute('aria-current');
    });
  }

  function scheduleChapter() {
    if (!frame) frame = requestAnimationFrame(syncChapter);
  }

  function updateStoryLayout() {
    const interactive = wideScreen.matches && !reduceMotion.matches;
    story.classList.toggle('is-interactive', interactive);
    if (interactive && !screenImages.length) {
      screenImages = chapters.map(chapter => {
        const image = chapter.querySelector('.chapter-photo').cloneNode(false);
        image.className = '';
        image.alt = '';
        return image;
      });
      screen.replaceChildren(...screenImages);
    }
    selected = -1;
    syncChapter();
  }
  story.classList.add('is-navigable');
  window.addEventListener('scroll', scheduleChapter, {passive: true});
  window.addEventListener('resize', scheduleChapter);
  window.addEventListener('hashchange', syncChapter);
  window.addEventListener('pageshow', syncChapter);
  wideScreen.addEventListener('change', updateStoryLayout);
  reduceMotion.addEventListener('change', updateStoryLayout);
  updateStoryLayout();
}
