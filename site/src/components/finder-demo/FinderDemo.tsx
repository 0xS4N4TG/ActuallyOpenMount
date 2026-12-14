"use client";

import { useEffect, useRef, useState } from "react";
import { BRAND } from "@/brand";
import { Ico } from "../Icons";
import { Logo } from "../Logo";
import { mountFinderDemo, type FinderDemoHandle } from "./engine";

const SCENES: [string, string][] = [
  ["tour", "Tour"],
  ["getinfo", "Get Info"],
  ["stream", "Open a 38 GB file"],
  ["google", "What Google sees"],
  ["trash", "Undo a delete"],
];

// The clickable fake Finder window under the hero, with its scene chips.
export function DemoStage() {
  const host = useRef<HTMLDivElement>(null);
  const demo = useRef<FinderDemoHandle | null>(null);
  const [scene, setScene] = useState("");
  const [playing, setPlaying] = useState(false);

  useEffect(() => {
    const el = host.current;
    if (!el) return;
    const d = mountFinderDemo(el, { name: BRAND.name, autoTour: true });
    demo.current = d;
    const sync = () => setPlaying(d.isPlaying());
    d.on("scenario", (id) => {
      setScene(String(id));
      sync();
    });
    d.on("interact", () => {
      setScene("");
      sync();
    });
    d.on("state", sync);
    sync();
    return () => {
      d.destroy();
      demo.current = null;
    };
  }, []);

  const toggle = () => {
    const d = demo.current;
    if (!d) return;
    if (d.isPlaying()) d.pause();
    else {
      d.resume();
      if (!d.isPlaying()) d.run("tour");
    }
    setPlaying(d.isPlaying());
  };

  return (
    <div className="stage" id="demo-stage">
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
        <button className="chip" type="button" aria-pressed={!playing} onClick={toggle}>
          <Ico id={playing ? "pause" : "play"} />
          <span>{playing ? "Pause" : "Play tour"}</span>
        </button>
        {SCENES.map(([id, label]) => (
          <button key={id} className="chip" type="button" aria-pressed={scene === id} onClick={() => demo.current?.run(id)}>
            {label}
          </button>
        ))}
      </div>
    </div>
  );
}
