const controls = new Map([...document.querySelectorAll("[data-control]")].map(button => [button.dataset.control, button]));
const profiles = [...document.querySelectorAll("[data-profile]")];
const showcase = document.querySelector(".feature-showcase");
const wheel = document.querySelector(".device-wheel-moving");
const shapes = new Map([...document.querySelectorAll("[data-shape]")].map(shape => [shape.dataset.shape, shape]));
const knob = controls.get("press");
const knobPrompt = knob.querySelector(".knob-prompt");
const shuttleMarks = document.querySelector(".device-shuttle-marks");
const premierePreview = document.querySelector("[data-premiere-preview]");
const timeline = document.querySelector("#demo-timeline");
const playhead = timeline.querySelector("[data-playhead]");
const demoToggle = document.querySelector("[data-demo-toggle]");
const status = document.querySelector("[data-demo-status]");
const exampleMode = document.querySelector("#example-mode");
const examplePosition = document.querySelector("#example-position");
const exampleControl = document.querySelector("#example-control");
const exampleAction = document.querySelector("#example-action");
const exampleKey = document.querySelector("#example-key");
const exampleDetail = document.querySelector("#example-detail");
const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
const endPosition = 7;

const exampleMappings = {
  premiere: {
    topLeft: ["Lift selected range", ";"],
    topMiddle: ["Stop playback", "K"],
    topRight: ["Insert source clip", ","],
    leftUpper: ["Go to previous edit", "↑"],
    leftLower: ["Mark In", "I"],
    rightUpper: ["Go to next edit", "↓"],
    rightLower: ["Mark Out", "O"],
    counterclockwise: ["Previous frame", "←"],
    clockwise: ["Next frame", "→"],
  },
  "after-effects": {
    topLeft: ["Set work area start", "B"],
    topMiddle: ["Play or stop preview", "Space"],
    topRight: ["Set work area end", "N"],
    leftUpper: ["Select layer below", "⌘↓"],
    leftLower: ["Go to composition start", "Home"],
    rightUpper: ["Select layer above", "⌘↑"],
    rightLower: ["Go to composition end", "End"],
    press: ["Play or stop preview", "Space"],
    counterclockwise: ["Previous frame", "Page Up"],
    clockwise: ["Next frame", "Page Down"],
    heldCounterclockwise: ["Back ten frames", "Shift + Page Up"],
    heldClockwise: ["Forward ten frames", "Shift + Page Down"],
  },
  lightroom: {
    topLeft: ["Flag as pick", "P"],
    topMiddle: ["Clear flag", "U"],
    topRight: ["Flag as rejected", "X"],
    leftUpper: ["Open Library Grid", "G"],
    leftLower: ["View before and after", "Y", "In the Develop module."],
    rightUpper: ["Open Develop", "D"],
    rightLower: ["Select Adjustment Brush", "K"],
    press: ["Toggle zoom", "Z"],
    counterclockwise: ["Previous Filmstrip photo", "←"],
    clockwise: ["Next Filmstrip photo", "→"],
    heldCounterclockwise: ["Decrease brush size", "[", "With the Adjustment Brush active."],
    heldClockwise: ["Increase brush size", "]", "With the Adjustment Brush active."],
  },
};

// Premiere Pro shorthand for each assigned pair of Shuttle positions.
const shuttleKeys = {
  "-6:-7": "J", "-6:-5": "L", "-4:-5": "J", "-4:-3": "L",
  "-2:-3": "J", "-2:-1": "L", "-1:0": "K",
  "0:-1": "J", "0:1": "L", "1:0": "K",
  "2:1": "J", "2:3": "L", "4:3": "J", "4:5": "L",
  "6:5": "J", "6:7": "L",
};

const demoSteps = [
  [560, "clockwise"], [1150, "press"], [1350, "clockwise"],
  [1500, "clockwise"], [800, "clockwise"], [1700, "counterclockwise"],
  [550, "counterclockwise"], [1400, "counterclockwise"],
  [1300, "counterclockwise"], [1350, "clockwise"], [1200, "press"],
  [1100, "clockwise"],
];

const marks = Array.from({ length: 2 * endPosition + 1 }, (_, index) => {
  const position = index - endPosition;
  const mark = document.createElementNS(shuttleMarks.namespaceURI, "line");
  mark.setAttribute("x1", "264");
  mark.setAttribute("y1", "227");
  mark.setAttribute("x2", "264");
  mark.setAttribute("transform", `rotate(${position * 10} 264 370)`);
  shuttleMarks.append(mark);
  return { position, mark };
});

const startingExample = {
  title: "Turn or click the dial",
  action: "Step one frame at a time",
  detail: "Click to enter Virtual Shuttle. Turn through positions to control playback speed and direction.",
};

let profile = "premiere";
let currentControl;
let example = startingExample;
let knobAngle = 0;
let shuttlePosition = null;
let playbackStep = 0;
let playheadX = 69;
let animationFrame = null;
let lastFrameTime = null;
let demoPlaying = !reducedMotion.matches;
let demoVisible = !("IntersectionObserver" in window);
let timelinePaused = false;
let demoIndex = 0;
let demoTimer = null;

const clamp = (value, min, max) => Math.max(min, Math.min(max, value));
const positionTitle = position => position === 0 ? "Center" : `${position < 0 ? "Left" : "Right"} ${Math.abs(position)}`;
const transitionTitle = (from, to) => `${positionTitle(from)} → ${positionTitle(to)}`;

function render() {
  const isPremiere = profile === "premiere";
  const shuttleActive = shuttlePosition !== null;
  status.setAttribute("aria-live", demoPlaying ? "off" : "polite");
  for (const [input, button] of controls) {
    const selected = isPremiere && button === knob ? shuttleActive : button === currentControl;
    button.setAttribute("aria-pressed", String(selected));
    shapes.get(input)?.classList.toggle("is-selected", selected);
  }
  for (const button of profiles) {
    button.setAttribute("aria-pressed", String(button.dataset.profile === profile));
  }

  knob.setAttribute("aria-label", isPremiere ? "Click Dial to Toggle" : "Dial Click");
  knobPrompt.hidden = !isPremiere;
  knobPrompt.textContent = shuttleActive ? "Exit" : "Click";
  shuttleMarks.toggleAttribute("hidden", !isPremiere);

  for (const { position, mark } of marks) {
    const current = position === shuttlePosition;
    const reached = shuttleActive && position >= Math.min(0, shuttlePosition) && position <= Math.max(0, shuttlePosition);
    mark.classList.toggle("is-current", current);
    mark.classList.toggle("is-reached", reached);
    mark.setAttribute("y2", current ? "248" : reached ? "243" : "238");
  }

  premierePreview.hidden = !isPremiere;
  exampleMode.hidden = !isPremiere;
  exampleMode.textContent = shuttleActive ? "Virtual Shuttle" : "Frame stepping";
  examplePosition.hidden = !shuttleActive;
  examplePosition.textContent = shuttleActive ? positionTitle(shuttlePosition) : "";
  exampleControl.textContent = example.title;
  exampleAction.textContent = example.action;
  exampleKey.hidden = !example.key;
  exampleKey.textContent = example.key ?? "";
  exampleDetail.hidden = !example.detail;
  exampleDetail.textContent = example.detail ?? "";
  demoToggle.textContent = demoPlaying ? "Pause demo" : "Play demo";

  wheel.style.setProperty("--knob-angle", `${knobAngle}deg`);
  timeline.dataset.playbackStep = String(playbackStep);
  renderPlayhead();
  syncPlayheadAnimation();
}

function renderPlayhead() {
  playhead.setAttribute("transform", `translate(${playheadX.toFixed(2)} 0)`);
}

function syncPlayheadAnimation() {
  const shouldMove = profile === "premiere" && playbackStep !== 0 && !timelinePaused &&
    demoVisible && !document.hidden && (!reducedMotion.matches || demoPlaying);
  if (shouldMove) {
    if (animationFrame === null) animationFrame = requestAnimationFrame(movePlayhead);
  } else {
    cancelAnimationFrame(animationFrame);
    animationFrame = null;
    lastFrameTime = null;
  }
}

function movePlayhead(time) {
  const elapsed = lastFrameTime === null ? 0 : Math.min((time - lastFrameTime) / 1000, 0.1);
  const speed = 8 * 2 ** (Math.abs(playbackStep) - 1);
  playheadX = clamp(playheadX + Math.sign(playbackStep) * speed * elapsed, 8, 232);
  renderPlayhead();
  lastFrameTime = time;
  animationFrame = null;
  if (playheadX !== (playbackStep < 0 ? 8 : 232)) syncPlayheadAnimation();
}

function sendTransport(key) {
  const previousStep = playbackStep;
  if (key === "K") {
    playbackStep = 0;
    return "Stop playback";
  }
  playbackStep = clamp(playbackStep + (key === "L" ? 1 : -1), -4, 4);
  if (playbackStep === 0) return "Slow to a stop";
  const direction = playbackStep < 0 ? "reverse" : "forward";
  if (Math.abs(playbackStep) < Math.abs(previousStep)) return `Slow ${direction} playback`;
  if (Math.abs(playbackStep) > 1) return `Speed up ${direction} playback`;
  return playbackStep < 0 ? "Play in reverse" : "Play forward";
}

function stepShuttle(direction) {
  const from = shuttlePosition;
  const to = clamp(from + direction, -endPosition, endPosition);
  if (to === from) {
    return { title: positionTitle(to), action: "End of the shuttle range", detail: "Turn back toward Center or click to exit." };
  }
  shuttlePosition = to;
  const title = transitionTitle(from, to);
  const key = shuttleKeys[`${from}:${to}`];
  if (!key) {
    return { title, action: playbackStep ? "Playback continues" : "No shortcut sent", detail: "This transition has no assigned shortcut." };
  }
  const action = sendTransport(key);
  const detail = key === "K" ? "Returning to Center stops playback." : "The transition sends the shortcut once.";
  return { title, action, key, detail };
}

function toggleShuttle() {
  if (shuttlePosition === null) {
    shuttlePosition = 0;
    return { title: "Enter Virtual Shuttle", action: "Ready at Center", detail: "Turn Left or Right to play. Click the dial again to exit." };
  }
  const from = shuttlePosition;
  const keys = [];
  while (shuttlePosition !== 0) {
    const result = stepShuttle(-Math.sign(shuttlePosition));
    if (result.key) keys.push(result.key);
  }
  shuttlePosition = null;
  return {
    title: from === 0 ? "Exit Virtual Shuttle" : transitionTitle(from, 0),
    action: keys.length ? "Stop playback and exit" : "Back to frame stepping",
    key: keys.join(" → "),
    detail: "Turn Left or Right to step one frame at a time.",
  };
}

function useControl(button) {
  currentControl = button;
  const input = button.dataset.control;
  const turn = Number(button.dataset.turn);
  if (turn) knobAngle += turn;

  if (profile === "premiere" && button === knob) {
    example = toggleShuttle();
  } else if (shuttlePosition !== null && turn) {
    example = stepShuttle(Math.sign(turn));
  } else {
    const [action, key, detail] = exampleMappings[profile][input] ?? ["Unassigned", "", "Assign a shortcut to this control in the profile."];
    if (profile === "premiere" && key === "K") sendTransport(key);
    if (profile === "premiere" && (input === "counterclockwise" || input === "clockwise")) {
      playbackStep = 0;
      playheadX = clamp(playheadX + Math.sign(turn) * 3, 8, 232);
    }
    example = { title: button.getAttribute("aria-label"), action, key, detail };
    if (profile === "premiere" && turn && key) {
      example.detail = "Outside Virtual Shuttle, each turn moves one frame.";
    }
  }
  render();
}

function resetPreview() {
  shuttlePosition = null;
  currentControl = undefined;
  playbackStep = 0;
  playheadX = 69;
  lastFrameTime = null;
  example = profile === "premiere" ? startingExample : {
    title: "Try a control",
    action: profile === "after-effects" ? "Navigate frames and layers" : "Review and flag photos",
    detail: "Select a button or turn the dial to see its mapping.",
  };
}

function scheduleDemo() {
  clearTimeout(demoTimer);
  if (!demoPlaying || !demoVisible || document.hidden) return;
  const [delay, input] = demoSteps[demoIndex];
  demoTimer = setTimeout(() => {
    if (demoIndex === 0) resetPreview();
    useControl(controls.get(input));
    demoIndex = (demoIndex + 1) % demoSteps.length;
    scheduleDemo();
  }, delay);
}

for (const [input, button] of controls) {
  button.disabled = false;
  const shape = shapes.get(input);
  button.addEventListener("pointerenter", () => shape?.classList.add("is-hovered"));
  button.addEventListener("pointerleave", () => shape?.classList.remove("is-hovered"));
  button.addEventListener("click", () => {
    demoPlaying = false;
    timelinePaused = false;
    useControl(button);
    scheduleDemo();
  });
}

for (const button of profiles) {
  button.addEventListener("click", () => {
    if (profile === button.dataset.profile) return;
    profile = button.dataset.profile;
    demoPlaying = false;
    timelinePaused = false;
    resetPreview();
    render();
    scheduleDemo();
  });
}

demoToggle.addEventListener("click", () => {
  demoPlaying = !demoPlaying;
  timelinePaused = !demoPlaying;
  if (demoPlaying) {
    demoIndex = 0;
    resetPreview();
  }
  render();
  scheduleDemo();
});

showcase.addEventListener("focusin", event => {
  if (demoPlaying && event.target !== demoToggle && event.target.matches("button")) {
    demoPlaying = false;
    timelinePaused = true;
    render();
    scheduleDemo();
  }
});

reducedMotion.addEventListener("change", event => {
  if (event.matches) {
    demoPlaying = false;
    timelinePaused = true;
    render();
    scheduleDemo();
  }
});

document.addEventListener("visibilitychange", () => {
  syncPlayheadAnimation();
  scheduleDemo();
});

if (!demoVisible) {
  const observer = new IntersectionObserver(([entry]) => {
    demoVisible = entry.isIntersecting;
    syncPlayheadAnimation();
    scheduleDemo();
  });
  observer.observe(showcase);
}

for (const element of document.querySelectorAll("[data-preview-controls]")) {
  element.hidden = false;
}
demoToggle.hidden = false;
render();
scheduleDemo();
