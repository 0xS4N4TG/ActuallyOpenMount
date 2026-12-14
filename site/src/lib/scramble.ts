import { useEffect, useState } from "react";

const A = "abcdefghijklmnopqrstuv0123456789"; // rclone crypt names are lower-case base32hex

// A stable, made-up "encrypted" name for display.
export function scramble(name: string): string {
  let h = 2166136261 >>> 0;
  let out = "";
  const n = 26 + (name.length % 4) * 4;
  for (let i = 0; i < n; i++) {
    h ^= name.charCodeAt(i % name.length) + i * 31;
    h = Math.imul(h, 16777619) >>> 0;
    out += A[h % 32];
  }
  return out;
}

export function scrambleFrame(final: string, t: number): string {
  return final
    .split("")
    .map((c, j) => (j < t * 3 ? c : A[(Math.random() * 32) | 0]))
    .join("");
}

const HEX = "0123456789abcdef";
export function noiseLine(): string {
  return Array.from({ length: 260 }, (_, i) => (i % 5 === 4 ? " " : HEX[(Math.random() * 16) | 0])).join("");
}

export function usePrefersReducedMotion(): boolean {
  const [reduce, setReduce] = useState(false);
  useEffect(() => {
    const mq = window.matchMedia("(prefers-reduced-motion: reduce)");
    setReduce(mq.matches);
    const on = () => setReduce(mq.matches);
    mq.addEventListener("change", on);
    return () => mq.removeEventListener("change", on);
  }, []);
  return reduce;
}

// Shows `final`, scrambling into it when `animate` is set.
export function useScrambleText(final: string, animate: boolean): string {
  const [text, setText] = useState(final);
  useEffect(() => {
    if (!animate) {
      setText(final);
      return;
    }
    let t = 0;
    const id = setInterval(() => {
      t++;
      setText(scrambleFrame(final, t));
      if (t * 3 >= final.length) {
        clearInterval(id);
        setText(final);
      }
    }, 24);
    return () => clearInterval(id);
  }, [final, animate]);
  return text;
}
