"use client";

import { useEffect, useRef, useState, type KeyboardEvent } from "react";
import { BRAND } from "@/brand";
import { noiseLine, scramble, usePrefersReducedMotion } from "@/lib/scramble";
import { Ico } from "../Icons";
import { Illo } from "../Illo";
import { Logo } from "../Logo";
import { Meadow } from "./Meadow";
import { Win } from "./Win";

const ROWS: [string, string, string][] = [
  ["folder", "Thesis 2027", "14 items"],
  ["folder", "Drone footage", "3 items"],
  ["vid", "meadow_4k.mov", "38.2 GB"],
  ["doc", "ctf_writeups.md", "24 KB"],
  ["doc", "passport_scan.pdf", "2.1 MB"],
];

const TABS = [
  { id: "files", label: "Your files" },
  { id: "names", label: "File names" },
  { id: "key", label: "Your key" },
  { id: "access", label: "Cloud access" },
] as const;

export function PrivacySection() {
  const reduce = usePrefersReducedMotion();
  const [tab, setTab] = useState<(typeof TABS)[number]["id"]>("files");
  const [noise, setNoise] = useState("");
  const timer = useRef<ReturnType<typeof setInterval> | null>(null);
  const noiseBox = useRef<HTMLDivElement>(null);

  const churn = () => {
    setNoise(noiseLine());
    if (reduce) return;
    if (timer.current) clearInterval(timer.current);
    let left = 4;
    timer.current = setInterval(() => {
      setNoise(noiseLine());
      if (--left <= 0 && timer.current) clearInterval(timer.current);
    }, 900);
  };
  useEffect(() => {
    setNoise(noiseLine());
    const el = noiseBox.current;
    let io: IntersectionObserver | undefined;
    if (el && "IntersectionObserver" in window) {
      io = new IntersectionObserver(
        (es) =>
          es.forEach((e) => {
            if (e.isIntersecting) {
              churn();
              io?.disconnect();
            }
          }),
        { threshold: 0.4 },
      );
      io.observe(el);
    }
    return () => {
      io?.disconnect();
      if (timer.current) clearInterval(timer.current);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const select = (id: (typeof TABS)[number]["id"]) => {
    setTab(id);
    if (id === "files") churn();
  };
  const onKey = (e: KeyboardEvent, i: number) => {
    const d = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
    if (!d) return;
    const next = TABS[(i + d + TABS.length) % TABS.length];
    select(next.id);
    document.getElementById("t-" + next.id)?.focus();
    e.preventDefault();
  };

  return (
    <section id="privacy">
      <div className="wrap">
        <div className="head">
          <h2>Your cloud stores your files without being able to read them</h2>
          <p className="lead">
            Your key is made on your Mac. Your files never pass through the developer: the only server of ours is a tiny service that holds half of each share link's key until the link expires.{" "}
            <a className="tlink" href="/privacy" style={{ color: "var(--p-ink)" }}>Read the privacy policy</a>.
          </p>
        </div>
        <div className="priv">
          <div className="tabs" role="tablist" aria-label="What stays private">
            {TABS.map((t, i) => (
              <button
                key={t.id}
                role="tab"
                id={"t-" + t.id}
                aria-controls={"p-" + t.id}
                aria-selected={tab === t.id}
                tabIndex={tab === t.id ? 0 : -1}
                onClick={() => select(t.id)}
                onKeyDown={(e) => onKey(e, i)}
              >
                {t.label}
              </button>
            ))}
          </div>

          <div className="pane" role="tabpanel" id="p-files" aria-labelledby="t-files" hidden={tab !== "files"}>
            <div className="panehead">
              <h3>Your cloud can&apos;t open a single file</h3>
              <p>Contents are encrypted on your Mac before they upload.</p>
            </div>
            <div className="twin">
              <Win title="Preview on your Mac">
                <div className="mbody">
                  <div className="film" style={{ aspectRatio: "16/8" }}>
                    <Meadow />
                  </div>
                  <div className="kv" style={{ marginTop: 10 }}>
                    <span>meadow_4k.mov</span>
                    <b>38.2 GB</b>
                  </div>
                </div>
              </Win>
              <div className="mid" aria-hidden="true">
                <span><Ico id="lock" /></span>
              </div>
              <Win title="The copy in your cloud">
                <div className="mbody" onMouseEnter={churn}>
                  <div className="noise" ref={noiseBox} aria-hidden="true">{noise}</div>
                  <div className="kv" style={{ marginTop: 10 }}>
                    <span>Readable by your cloud</span>
                    <b>Nothing</b>
                  </div>
                </div>
              </Win>
            </div>
          </div>

          <div className="pane" role="tabpanel" id="p-names" aria-labelledby="t-names" hidden={tab !== "names"}>
            <div className="panehead">
              <h3>File names are scrambled too</h3>
              <p>Your cloud sees approximate sizes and dates, nothing more.</p>
            </div>
            <div className="twin">
              <Win title="In Finder" right="0 bytes on Mac">
                <div className="mbody">
                  {ROWS.map(([k, n, s]) => (
                    <div className="lrow" key={n}>
                      <Ico id={k} />
                      <span className="n">{n}</span>
                      <span className="s">{s}</span>
                    </div>
                  ))}
                </div>
              </Win>
              <div className="mid" aria-hidden="true">
                <span><Ico id="lock" /></span>
              </div>
              <Win title="In your cloud">
                <div className="mbody enc">
                  {ROWS.map(([, n, s]) => (
                    <div className="lrow" key={n}>
                      <Ico id="blob" />
                      <span className="n">{scramble(n)}</span>
                      <span className="s">{s}</span>
                    </div>
                  ))}
                </div>
              </Win>
            </div>
          </div>

          <div className="pane" role="tabpanel" id="p-key" aria-labelledby="t-key" hidden={tab !== "key"}>
            <div className="panehead">
              <h3>One password, and a recovery key only you hold</h3>
              <p>Your password locks the key. The recovery key gets you back in if you forget it.</p>
            </div>
            <div className="twin">
              <div className="keycard">
                <Logo size={44} className="mk" />
                <h4>Unlock on a new Mac</h4>
                <p>Type your password to open your files here.</p>
                <div className="field">••••••••••••</div>
                <span className="fakebtn">Unlock</span>
              </div>
              <div className="mid" aria-hidden="true">
                <span><Ico id="key" /></span>
              </div>
              <div className="keycard">
                <Illo name="key" size={64} className="mk" />
                <h4>Your recovery key</h4>
                <p>Shown once. Print it or keep it in a password manager.</p>
                <div className="rkey" aria-label="Example recovery key">7KQ2-WD9M-X4RP-HL6T-ZC3N-8VBE-J5GA-2MQY</div>
                <p style={{ margin: "8px 0 0", fontSize: 12.5 }}>Example only</p>
              </div>
            </div>
          </div>

          <div className="pane" role="tabpanel" id="p-access" aria-labelledby="t-access" hidden={tab !== "access"}>
            <div className="panehead">
              <h3>It only reaches what you give it</h3>
              <p>Narrow access on both clouds. Never your whole account.</p>
            </div>
            <div className="twin">
              <div className="keycard" style={{ textAlign: "left" }}>
                <p className="plabel">With Google Drive:</p>
                <h4 className="mono">drive.file</h4>
                <p style={{ margin: "6px 0 14px" }}>
                  Create and read the encrypted files {BRAND.name} makes in its own folder. Your other files stay out
                  of reach.
                </p>
                <h4 className="mono">drive.appdata</h4>
                <p style={{ margin: "6px 0 0" }}>
                  Keep one file, your password-locked key, in Drive&apos;s hidden app folder so your other Macs can
                  unlock the drive.
                </p>
              </div>
              <div className="mid" aria-hidden="true">
                <span><Ico id="check" /></span>
              </div>
              <div className="keycard" style={{ textAlign: "left" }}>
                <p className="plabel">With R2, B2 or Dropbox:</p>
                <h4>One bucket or folder</h4>
                <p style={{ margin: "6px 0 0" }}>
                  R2 gets a key for the one bucket you choose, renewed every 8 hours. A B2 key works for one bucket,
                  and Dropbox shows the app only its own folder. The rest of your account stays out of reach.
                </p>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
