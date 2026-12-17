"use client";

import { useEffect, useRef, useState } from "react";
import { BRAND } from "@/brand";
import { CycleWord } from "../CycleWord";

// The first word is a CycleWord (Google, Cloudflare). The rest is the TEXT
// that flies in letter by letter; the cycling word flies in as one piece.
const NAME = "Your cloud provider only sees noise";
const REST = "only sees noise";

// Letters fly into place as the statement rises through the screen. The
// reference does this on wide screens only, and never with reduced motion.
export function Statement() {
  const h = useRef<HTMLHeadingElement>(null);
  const [armed, setArmed] = useState(false);

  useEffect(() => {
    const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!reduce && window.innerWidth >= 640) setArmed(true);
  }, []);

  useEffect(() => {
    const el = h.current;
    if (!armed || !el) return;
    const chars = [...el.querySelectorAll<HTMLElement>(".c")];
    let a = 0x9e3779b1;
    const rnd = () => {
      a = (a + 0x6d2b79f5) | 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
    const n = chars.length;
    const seeds = chars.map((_, i) => ({
      x: (rnd() * 2 - 1) * 1.5,
      y: (0.5 + rnd() * 1.3) * (rnd() < 0.55 ? 1 : -1),
      r: (rnd() * 2 - 1) * 46,
      at: (i / Math.max(1, n - 1)) * 0.5,
    }));
    const clamp = (v: number) => Math.min(1, Math.max(0, v));
    const quint = (t: number) => 1 - Math.pow(1 - t, 5);
    let on = false;
    let raf = 0;
    const draw = () => {
      raf = 0;
      const r = el.getBoundingClientRect();
      const vh = window.innerHeight;
      const t = clamp((vh - r.top) / (vh * 0.5));
      chars.forEach((c, i) => {
        const k = seeds[i];
        const e = quint(clamp((t - k.at * 0.6) / 0.4));
        const u = 1 - e;
        c.style.transform =
          u < 0.002 ? "" : `translate(${(k.x * u).toFixed(3)}em,${(k.y * u).toFixed(3)}em) rotate(${(k.r * u).toFixed(2)}deg)`;
        c.style.opacity = u < 0.002 ? "" : (0.08 + 0.92 * e).toFixed(3);
      });
    };
    const tick = () => {
      if (on && !raf) raf = requestAnimationFrame(draw);
    };
    const io = new IntersectionObserver(
      (es) =>
        es.forEach((e) => {
          on = e.isIntersecting;
          tick();
        }),
      { rootMargin: "30% 0px" },
    );
    io.observe(el);
    window.addEventListener("scroll", tick, { passive: true });
    window.addEventListener("resize", tick);
    draw();
    return () => {
      io.disconnect();
      window.removeEventListener("scroll", tick);
      window.removeEventListener("resize", tick);
      if (raf) cancelAnimationFrame(raf);
    };
  }, [armed]);

  return (
    <section className="statement tint" id="statement">
      <div className="wrap">
        <h2 ref={h} aria-label={NAME}>
          <span className={armed ? "c" : undefined} aria-hidden="true">
            <CycleWord words={["Google", "Dropbox", "Cloudflare", "Backblaze"]} label="your cloud provider" still="Your cloud" hold />
          </span>{" "}
          {armed
            ? REST.split(/\s+/).map((w, wi, all) => (
                <span key={wi}>
                  <span className="w" aria-hidden="true">
                    {[...w].map((c, ci) => (
                      <span className="c" key={ci}>{c}</span>
                    ))}
                  </span>
                  {wi < all.length - 1 ? " " : null}
                </span>
              ))
            : REST}
        </h2>
        <p className="lead">
          File contents and file names are encrypted on your Mac before upload. {BRAND.name} has no servers that see your files, and your cloud
          only ever stores the encrypted copy.
        </p>
      </div>
    </section>
  );
}
