"use client";

import { useEffect, useState } from "react";
import { BRAND, LINKS } from "@/brand";
import { Ico } from "./Icons";
import { Logo } from "./Logo";

// Sticky nav from the reference. Links are root-relative so the same header
// works on the landing page and on the other pages.
export function Header() {
  const [scrolled, setScrolled] = useState(false);
  useEffect(() => {
    const on = () => setScrolled(window.scrollY > 8);
    on();
    window.addEventListener("scroll", on, { passive: true });
    return () => window.removeEventListener("scroll", on);
  }, []);
  return (
    <header className={"nav" + (scrolled ? " scrolled" : "")}>
      <nav className="wrap" aria-label="Main">
        <a className="brand" href="/">
          <Logo size={30} />
          <span>{BRAND.name}</span>
        </a>
        <div className="navlinks">
          <a className="tlink" href="/#features">Features</a>
          <a className="tlink" href="/#security">How it works</a>
          <a className="tlink" href="/privacy">Privacy</a>
          <a className="tlink" href="/#pricing">Pricing</a>
          <a className="tlink" href="/#faq">Questions</a>
        </div>
        <div className="navr">
          <a className="iconlink" href={LINKS.repo} aria-label="Source code on GitHub">
            <Ico id="gh" />
          </a>
          <a className="btn primary sm" href={LINKS.download}>
            <Ico id="dl" />
            Download
          </a>
        </div>
      </nav>
    </header>
  );
}
