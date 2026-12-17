"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { BRAND } from "@/brand";
import { Ico } from "../Icons";
import { Logo } from "../Logo";
import { mountFinderDemo, type FinderDemoHandle } from "./engine";

// Scenes in the order the page scroll steps through them.
const SCENES: [string, string][] = [
  ["getinfo", "Get Info"],
  ["stream", "Open a 38 GB file"],
  ["google", "What your cloud sees"],
  ["share", "Copy a share link"],
  ["trash", "Recently Deleted"],
];

const PIN_QUERY = "(min-width: 900px) and (min-height: 680px) and (prefers-reduced-motion: no-preference)";
const STICKY_TOP = 76; // px below the viewport top where the window pins
const SCROLL_VH = 4.2; // pinned scroll distance, in viewport heights
const HOLD = 0.85; // share of each scene's scroll span used for the scene itself; the rest holds the final frame

const clamp = (v: number, a: number, b: number) => Math.min(b, Math.max(a, v));

// The clickable fake Finder window under the hero, with its scene chips.
// On wide screens the window pins while the page scrolls and the scenes follow
// the scroll position (normal scrolling, nothing hijacked). On phones and with
// reduced motion there is no pinning: tap a chip to play a scene.
export function DemoStage() {
  const host = useRef<HTMLDivElement>(null);
  const wrap = useRef<HTMLDivElement>(null);
  const stage = useRef<HTMLDivElement>(null);
  const demo = useRef<FinderDemoHandle | null>(null);
  const pinnedRef = useRef(false);
  const manual = useRef<number | null>(null); // scene index the visitor took over by clicking inside the window
  const lastIdx = useRef(-1);
  const [scene, setScene] = useState("");
  const [pinned, setPinned] = useState(false);
  const [wrapH, setWrapH] = useState<number | undefined>(undefined);

  // Mount the engine once.
  useEffect(() => {
    const el = host.current;
    if (!el) return;
    const d = mountFinderDemo(el, { name: BRAND.name, autoTour: false });
    demo.current = d;
    d.on("scenario", (id) => setScene(String(id)));
    d.on("interact", () => {
      setScene("");
      if (pinnedRef.current) manual.current = lastIdx.current;
    });
    return () => {
      d.destroy();
      demo.current = null;
    };
  }, []);

  // Decide between pinned and tap-to-play.
  useEffect(() => {
    const mq = window.matchMedia(PIN_QUERY);
    const apply = () => {
      pinnedRef.current = mq.matches;
      setPinned(mq.matches);
      if (!mq.matches) {
        demo.current?.scrubTo(null, 0);
        manual.current = null;
        lastIdx.current = -1;
      }
    };
    apply();
    mq.addEventListener("change", apply);
    return () => mq.removeEventListener("change", apply);
  }, []);

  // Pinned: size the tall wrapper, then map scroll position to scene + progress.
  useEffect(() => {
    if (!pinned) {
      setWrapH(undefined);
      return;
    }
    const size = () => {
      const st = stage.current;
      if (st) setWrapH(Math.round(st.offsetHeight + window.innerHeight * SCROLL_VH));
    };
    size();

    let raf = 0;
    const update = () => {
      raf = 0;
      const w = wrap.current;
      const d = demo.current;
      if (!w || !d) return;
      const span = window.innerHeight * SCROLL_VH;
      const P = (STICKY_TOP - w.getBoundingClientRect().top) / span;
      if (P <= 0) {
        manual.current = null;
        if (lastIdx.current !== -2) {
          lastIdx.current = -2;
          d.scrubTo(null, 0);
        }
        return;
      }
      const f = clamp(P, 0, 1) * SCENES.length;
      const idx = Math.min(SCENES.length - 1, Math.floor(f));
      if (manual.current !== null) {
        if (manual.current === idx) return; // the visitor is driving this scene themselves
        manual.current = null;
      }
      lastIdx.current = idx;
      const local = clamp((f - idx) / HOLD, 0, 1);
      d.scrubTo(SCENES[idx][0], local);
    };
    const onScroll = () => {
      if (!raf) raf = requestAnimationFrame(update);
    };
    const onResize = () => {
      size();
      onScroll();
    };
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onResize, { passive: true });
    const warm = window.setTimeout(() => demo.current?.warm(), 1200);
    update();
    return () => {
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("resize", onResize);
      window.clearTimeout(warm);
      if (raf) cancelAnimationFrame(raf);
    };
  }, [pinned]);

  const scrollToScene = useCallback((i: number) => {
    const w = wrap.current;
    if (!w) return;
    const span = window.innerHeight * SCROLL_VH;
    const top = w.getBoundingClientRect().top + window.scrollY;
    const P = i < 0 ? 0.0005 : (i + 0.04) / SCENES.length;
    manual.current = null;
    lastIdx.current = -1;
    window.scrollTo({ top: Math.round(top - STICKY_TOP + P * span), behavior: "smooth" });
  }, []);

  const onChip = (i: number) => {
    if (pinned) scrollToScene(i);
    else demo.current?.run(SCENES[i][0]);
  };

  return (
    <div className={"pin" + (pinned ? " on" : "")} ref={wrap} style={wrapH ? { height: wrapH } : undefined}>
      <div className="stage" id="demo-stage" ref={stage}>
        <div className="menubar" aria-hidden="true">
          <Ico id="apple" className="apple" />
          <b>Finder</b>
          <span className="opt">File</span>
          <span className="opt">Edit</span>
          <span className="opt">View</span>
          <span className="opt">Go</span>
          <span className="opt">Window</span>
          <span className="r">
            <Logo size={16} />
          </span>
        </div>
        <div className="stagein">
          <div id="demo" ref={host} role="region" aria-label="Interactive Finder window: click, double-click or right-click any file" />
          <noscript>
            <div className="demofallback">The Finder demo needs JavaScript.</div>
          </noscript>
        </div>
        <div className="stagebar" role="group" aria-label="Demo scenes">
          {pinned ? (
            <button className="chip" type="button" onClick={() => onChip(-1)}>
              <Ico id="play" />
              <span>Replay</span>
            </button>
          ) : (
            <button className="chip" type="button" onClick={() => demo.current?.run("tour")}>
              <Ico id="play" />
              <span>Play tour</span>
            </button>
          )}
          {SCENES.map(([id, label], i) => (
            <button key={id} className="chip" type="button" aria-pressed={scene === id} onClick={() => onChip(i)}>
              {label}
            </button>
          ))}
          {pinned && <span className="scrollhint">Scroll to step through</span>}
        </div>
      </div>
    </div>
  );
}
