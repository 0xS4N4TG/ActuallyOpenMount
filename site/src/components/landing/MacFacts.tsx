"use client";

import { useState } from "react";
import { LINKS, REQUIREMENTS } from "@/brand";
import { Ico } from "../Icons";
import { Illo } from "../Illo";

const FACTS: [string, string, string][] = [
  ["window", "In the Finder sidebar", "A File Provider extension, like other cloud drives. Files take no space until you open them."],
  ["laptop", REQUIREMENTS, "It looks best on macOS 26."],
  ["lock", "Encrypted on your Mac", "XSalsa20-Poly1305 for contents, AES-EME for names. That's rclone's crypt format."],
  ["key", "One password, one recovery key", "The password locks your key. The recovery key gets you back in if you forget it."],
  ["keep", "Keep Downloaded", "Keep a file on your Mac, or Remove Download to free the space. Kept on This Mac lists what you've kept."],
  ["trash", "Recently Deleted", "Deleted files wait in Recently Deleted, still encrypted. Restore them any time within 30 days, on every cloud."],
  ["clock", "File versions", "With Google Drive, go back to an earlier version of a file."],
  ["search", "Quick search", "Press ⌃⌥O to search your drive from anywhere."],
  ["link", "Expiring share links", "Right-click a file or folder and choose Copy Lockling Link. A folder downloads as a .zip. The key sits after the “#”, and the link expires after 7 days. Share links use Google Drive for now."],
  ["cloud", "Your own cloud", "Google Drive, Dropbox, or your own R2 or B2 bucket. No server of ours sits in between; share links only check a small expiry service."],
  ["stream", "Streams on demand", "Open a big file and only the part you read is downloaded."],
  ["code", "Open source", "GPL-3.0 licensed. Read it, fork it or build it yourself."],
];

export function MacFacts() {
  const [k, setK] = useState(0);
  return (
    <section className="tint" id="mac">
      <div className="wrap macgrid">
        <div>
          <div className="icons" role="group" aria-label="Mac details">
            {FACTS.map(([i, t], j) => (
              <button key={t} type="button" aria-pressed={k === j} aria-label={t} onClick={() => setK(j)} onMouseEnter={() => setK(j)}>
                <Illo name={i} size={96} />
              </button>
            ))}
          </div>
          <div className="fact" aria-live="polite">
            <b>{FACTS[k][1]}</b>
            <span>{FACTS[k][2]}</span>
          </div>
        </div>
        <div className="maccopy">
          <h2>A menu-bar app with a real Finder drive</h2>
          <p className="lead">
            It lives in your menu bar and adds a File Provider extension, so the drive shows up in the Finder sidebar
            and files stream when you open them. It needs {REQUIREMENTS} and looks best on macOS 26.
          </p>
          <a className="more tlink" href={LINKS.repo}>
            Read the source code
            <Ico id="arrow" />
          </a>
        </div>
      </div>
    </section>
  );
}
