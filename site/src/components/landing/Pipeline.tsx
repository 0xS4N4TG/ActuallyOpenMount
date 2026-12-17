"use client";

import { useEffect, useRef, useState } from "react";
import { BRAND } from "@/brand";
import { usePrefersReducedMotion } from "@/lib/scramble";
import { Illo } from "../Illo";

const STOPS: { icon: string; name: string; sub: string; h: string; p: string; code: string }[] = [
  {
    icon: "window",
    name: "Finder",
    sub: "You save a file",
    h: "You save a file in Finder",
    p: "Any app writes to the drive as if it were a normal folder. There is no new file browser to learn.",
    code: `Finder › ${BRAND.name} › Thesis 2027\n  chapter_3.docx   saved`,
  },
  {
    icon: "disk",
    name: "File Provider",
    sub: "Handled on your Mac",
    h: "macOS hands it to the app",
    p: "The drive is a File Provider extension, the same mechanism other cloud drives use. Files take no space until you open them, and they stream on demand.",
    code: "Shown in the Finder sidebar\nMenu-bar app in the background",
  },
  {
    icon: "lock",
    name: "Encrypt",
    sub: "Sealed with your key",
    h: "Encrypted on your Mac",
    p: "Contents are encrypted with XSalsa20-Poly1305 and names with AES-EME, which is rclone's crypt format. All of it happens before anything is sent.",
    code: "chapter_3.docx\n  → q3v1kd8g0snm2h7rj5ub4tpc6e",
  },
  {
    icon: "cloud",
    name: "Your cloud",
    sub: "Scrambled copy",
    h: "Your cloud stores an encrypted copy",
    p: "Uploads go to your own Google Drive, Dropbox, R2 or B2 storage. The app can only reach what you gave it, and the provider sees approximate sizes and dates, not contents or names.",
    code: `Your cloud › ${BRAND.name}\n  q3v1kd8g0snm2h7rj5ub4tpc6e   1.2 MB`,
  },
  {
    icon: "link",
    name: "Share link",
    sub: "Only if you share",
    h: "Sharing makes a separate copy",
    p: "A share link carries its own key after the “#”. The recipient's browser decrypts it, no account needed, and the link expires after 7 days. Share links use Google Drive for now.",
    code: `${BRAND.domain}/s#<file>.<key>\n  expires in 7 days`,
  },
];

export function Pipeline() {
  const reduce = usePrefersReducedMotion();
  const [i, setI] = useState(0);
  const box = useRef<HTMLDivElement>(null);
  const auto = useRef<{ id: ReturnType<typeof setInterval> | null; n: number }>({ id: null, n: 0 });

  useEffect(() => {
    const el = box.current;
    const a = auto.current;
    if (reduce || !el || !("IntersectionObserver" in window)) return;
    const stop = () => {
      if (a.id) clearInterval(a.id);
      a.id = null;
    };
    const io = new IntersectionObserver(
      (es) =>
        es.forEach((e) => {
          if (e.isIntersecting && a.id === null && a.n < 4) {
            a.id = setInterval(() => {
              a.n++;
              setI(a.n);
              if (a.n >= 4) stop();
            }, 2600);
          } else if (!e.isIntersecting && a.id) stop();
        }),
      { threshold: 0.5 },
    );
    io.observe(el);
    return () => {
      io.disconnect();
      stop();
    };
  }, [reduce]);

  const pick = (k: number) => {
    const a = auto.current;
    if (a.id) clearInterval(a.id);
    a.id = null;
    a.n = 9;
    setI(k);
  };
  const s = STOPS[i];
  return (
    <section className="tint" id="security">
      <div className="wrap">
        <div className="head">
          <h2>How a file travels from Finder to your cloud</h2>
          <p className="lead">Every step before the upload runs on your Mac. Tap a stop to see what happens to the file there.</p>
        </div>
        <div className="pipe">
          <div className="nodes" ref={box} role="group" aria-label="Steps a file goes through">
            <span className="packet" aria-hidden="true" style={{ left: 10 + i * 20 + "%" }} />
            {STOPS.map((n, k) => (
              <button key={n.name} className="node" aria-pressed={i === k} onClick={() => pick(k)}>
                <span className="dot"><Illo name={n.icon} size={60} /></span>
                <b>{n.name}</b>
                <small>{n.sub}</small>
              </button>
            ))}
          </div>
          <div className="ndetail" aria-live="polite">
            <div>
              <h3>{s.h}</h3>
              <p>{s.p}</p>
            </div>
            <code>{s.code}</code>
          </div>
        </div>
      </div>
    </section>
  );
}
