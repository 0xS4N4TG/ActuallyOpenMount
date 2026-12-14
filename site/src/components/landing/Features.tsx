"use client";

import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { BRAND } from "@/brand";
import { scramble, useScrambleText, usePrefersReducedMotion } from "@/lib/scramble";
import { Ico } from "../Icons";
import { Illo } from "../Illo";
import { Win } from "./Win";

const SAMPLE: [string, string, string][] = [
  ["folder", "Thesis 2027", "14 items"],
  ["folder", "Drone footage", "3 items"],
  ["vid", "goa_sunset_4k.mov", "38.2 GB"],
  ["doc", "ctf_writeups.md", "24 KB"],
  ["doc", "passport_scan.pdf", "2.1 MB"],
];

function Card({ viz, icon, title, children }: { viz: ReactNode; icon: string; title: string; children: ReactNode }) {
  return (
    <article className="card">
      <div className="viz">{viz}</div>
      <div className="copy">
        <h3>
          <Illo name={icon} size={52} />
          {title}
        </h3>
        <p>{children}</p>
      </div>
    </article>
  );
}

function Check() {
  return <Ico id="check" />;
}

/* 1. Shows up in Finder: drop a folder in */
const FOLDERS = [
  { label: "Goa trip", size: "6.4 GB" },
  { label: "Band practice", size: "2.1 GB" },
  { label: "Thesis", name: "Thesis 2027", size: "380 MB" },
];
function DropCard() {
  const reduce = usePrefersReducedMotion();
  const [sel, setSel] = useState(0);
  const [pct, setPct] = useState(0);
  const [running, setRunning] = useState(false);
  const f = FOLDERS[sel];
  useEffect(() => {
    if (!running) return;
    const id = setInterval(() => setPct((p) => Math.min(100, p + (reduce ? 100 : 4))), 90);
    return () => clearInterval(id);
  }, [running, reduce]);
  useEffect(() => {
    if (pct >= 100) setRunning(false);
  }, [pct]);
  const done = pct >= 100;
  const start = () => {
    if (running) return;
    setPct(reduce ? 100 : 4);
    setRunning(true);
  };
  const pick = (i: number) => {
    setSel(i);
    setRunning(false);
    setPct(0);
  };
  return (
    <Card
      icon="window"
      title="Shows up in the Finder sidebar"
      viz={
        <Win title="Finder" right={BRAND.name}>
          <div className="mbody">
            <div className="chips" role="group" aria-label="Pick a folder">
              {FOLDERS.map((x, i) => (
                <button key={x.label} className="mini" aria-pressed={sel === i} onClick={() => pick(i)}>
                  {x.label}
                </button>
              ))}
            </div>
            <button className="drop" type="button" onClick={start}>
              <Ico id="folder" />
              <span>
                <b>{f.name ?? f.label}</b>
                <small>{f.size} folder · tap to drop it in</small>
              </span>
              <span className="kv">
                <b>{done ? "Done" : pct > 0 ? pct + "%" : "Drop"}</b>
              </span>
            </button>
            <div className="bar" style={{ marginTop: 10 }}>
              <i style={{ width: pct + "%" }} />
            </div>
            <div className="kv" style={{ marginTop: 6 }}>
              <span>
                {done ? (
                  <span className="tagok">
                    <Check />
                    Saved to your Drive
                  </span>
                ) : pct > 0 ? (
                  "Encrypting on your Mac"
                ) : (
                  "Ready"
                )}
              </span>
              <span>{pct > 0 ? f.size : ""}</span>
            </div>
          </div>
        </Win>
      }
    >
      Drag files in and open them in any app. The drive sits in the Finder sidebar, like your other cloud drives.
    </Card>
  );
}

/* 2. Encrypts files and names */
function EncRow({ kind, name, size, enc, animate }: { kind: string; name: string; size: string; enc: boolean; animate: boolean }) {
  const final = enc ? scramble(name) : name;
  const text = useScrambleText(final, animate && enc);
  return (
    <div className="lrow">
      <Ico id={enc ? "blob" : kind} />
      <span className="n">{text}</span>
      <span className="s">{size}</span>
    </div>
  );
}
function EncryptCard() {
  const [drive, setDrive] = useState(false);
  const [touched, setTouched] = useState(false);
  return (
    <Card
      icon="lock"
      title="Encrypts files and their names"
      viz={
        <Win
          bare={
            <div className="seg" role="group" aria-label="Which side">
              <button aria-pressed={!drive} onClick={() => { setDrive(false); setTouched(true); }}>Your Mac</button>
              <button aria-pressed={drive} onClick={() => { setDrive(true); setTouched(true); }}>Google Drive</button>
            </div>
          }
        >
          <div className={"mbody" + (drive ? " enc" : "")}>
            {SAMPLE.map(([k, n, s]) => (
              <EncRow key={n} kind={k} name={n} size={s} enc={drive} animate={touched} />
            ))}
          </div>
        </Win>
      }
    >
      Contents and names are encrypted on your Mac before they upload. Flip the switch to compare.
    </Card>
  );
}

/* 3. Streams on demand */
function StreamCard() {
  const [i, setI] = useState(0);
  const [have, setHave] = useState<number[]>([0, 1]);
  const onInput = (v: number) => {
    setI(v);
    setHave((h) => {
      const s = new Set(h);
      s.add(v);
      if (v + 1 < 40) s.add(v + 1);
      return [...s];
    });
  };
  const mb = 24 + (have.length - 2) * 31;
  return (
    <Card
      icon="stream"
      title="Streams on demand"
      viz={
        <Win title="goa_sunset_4k.mov" right="38.2 GB">
          <div className="mbody">
            <div className="film">
              <i style={{ left: (i / 39) * 100 + "%" }} />
            </div>
            <label className="vh" htmlFor="scrub">Jump to a point in the film</label>
            <input className="scrub" id="scrub" type="range" min={0} max={39} value={i} onChange={(e) => onInput(+e.target.value)} />
            <div className="chunks" aria-hidden="true">
              {Array.from({ length: 40 }, (_, j) => (
                <b key={j} className={have.includes(j) ? "on" : ""} />
              ))}
            </div>
            <div className="kv">
              <span>Downloaded so far</span>
              <b>{(mb < 1000 ? mb + " MB" : (mb / 1000).toFixed(2) + " GB") + " of 38.2 GB"}</b>
            </div>
          </div>
        </Win>
      }
    >
      Only the parts an app reads come down. Drag the slider through a 38 GB film and watch how little moves.
    </Card>
  );
}

/* 4. Zero bytes, Keep Downloaded, Remove Download */
function SpaceCard() {
  const [disk, setDisk] = useState<"none" | "opened" | "kept">("none");
  const label = disk === "none" ? "Zero bytes on disk" : disk === "opened" ? "4.2 MB on disk, just what was read" : "2.4 GB on disk, kept";
  return (
    <Card
      icon="ghost"
      title="Takes no space until opened"
      viz={
        <Win title="field_recordings.zip Info">
          <div className="mbody">
            <div className="infohead">
              <Ico id="doc" />
              <div>
                <b>field_recordings.zip</b>
                <span>2.4 GB</span>
              </div>
            </div>
            <dl className="info">
              <dt>Kind</dt>
              <dd>ZIP archive</dd>
              <dt>Size</dt>
              <dd>
                2,400,000,000 bytes <span className="hl">({label})</span>
              </dd>
              <dt>Where</dt>
              <dd>{BRAND.name} › Research</dd>
            </dl>
            <div style={{ display: "flex", gap: 8, marginTop: 14, flexWrap: "wrap" }}>
              <button className="mini" onClick={() => setDisk((d) => (d === "kept" ? d : "opened"))}>Open it</button>
              {disk === "kept" ? (
                <button className="mini" onClick={() => setDisk("none")}>Remove Download</button>
              ) : (
                <button className="mini" onClick={() => setDisk("kept")}>Keep Downloaded</button>
              )}
            </div>
          </div>
        </Win>
      }
    >
      A file shows its full size but uses zero bytes until you open it. Keep Downloaded holds a copy on your Mac, and
      Remove Download gives the space back.
    </Card>
  );
}

/* 5. Recently Deleted */
const TRASH: [string, string][] = [
  ["thesis_draft_v6.docx", "2 days ago"],
  ["beat_tape_master.wav", "5 days ago"],
  ["itr_2026_ack.pdf", "12 days ago"],
];
function RestoreButton({ done: init, label, doneLabel, icon }: { done?: boolean; label: string; doneLabel: string; icon: string }) {
  const [done, setDone] = useState(!!init);
  return (
    <button className={"mini" + (done ? " done" : "")} disabled={done} onClick={() => setDone(true)}>
      <Ico id={done ? "check" : icon} />
      {done ? doneLabel : label}
    </button>
  );
}
function DeletedCard() {
  return (
    <Card
      icon="trash"
      title="Keeps deleted files for 30 days"
      viz={
        <Win title="Recently Deleted" right="kept 30 days">
          <div className="mbody">
            {TRASH.map(([n, d]) => (
              <div className="lrow" key={n}>
                <Ico id="doc" />
                <span className="n">
                  {n}
                  <br />
                  <small>Deleted {d}</small>
                </span>
                <RestoreButton label="Restore" doneLabel="Restored" icon="undo" />
              </div>
            ))}
          </div>
        </Win>
      }
    >
      Deleted files wait in Recently Deleted, still encrypted, so a slip is easy to undo.
    </Card>
  );
}

/* 6. Versions */
const VERS: [string, boolean][] = [
  ["Today, 2:18 PM", true],
  ["Yesterday, 11:40 PM", false],
  ["Dec 9, 6:05 PM", false],
  ["Dec 2, 9:12 AM", false],
];
function VersionsCard() {
  return (
    <Card
      icon="clock"
      title="Brings back older versions"
      viz={
        <Win title="Versions of chapter_3.docx">
          <div className="mbody">
            {VERS.map(([d, cur]) => (
              <div className="lrow" key={d}>
                <Ico id="clock" style={{ color: "var(--p-muted)" }} />
                <span className="n">{d}</span>
                {cur ? <span className="s">Current</span> : <RestoreButton label="Restore" doneLabel="Restored" icon="undo" />}
              </div>
            ))}
          </div>
        </Win>
      }
    >
      Go back to an earlier version of a file whenever you need one.
    </Card>
  );
}

/* 7. Share links */
function ShareCard() {
  const [days, setDays] = useState(7);
  const [made, setMade] = useState(false);
  return (
    <Card
      icon="link"
      title="Shares with a link that expires"
      viz={
        <Win title="Share link" right="one file or a folder">
          <div className="mbody">
            <div className="infohead">
              <Ico id="folder" />
              <div>
                <b>trip_photos</b>
                <span>Folder, downloaded as a .zip</span>
              </div>
            </div>
            <label className="kv" htmlFor="days" style={{ alignItems: "center" }}>
              <span>Expires after</span>
              <b>{days} {days === 1 ? "day" : "days"}</b>
            </label>
            <input
              className="scrub"
              id="days"
              type="range"
              min={1}
              max={90}
              value={days}
              onChange={(e) => {
                setDays(+e.target.value);
                setMade(false);
              }}
            />
            <button className="drop" type="button" onClick={() => setMade(true)} style={{ gridTemplateColumns: "minmax(0,1fr) auto" }}>
              <span>
                <b>{made ? "Link ready" : "Create link"}</b>
                <small className="mono" style={{ wordBreak: "break-all" }}>
                  {made ? `${BRAND.domain}/s#F2k9…Rt.Vb8…uA` : "The key goes after the #"}
                </small>
              </span>
              <span className="kv"><b>{made ? "Ready" : ""}</b></span>
            </button>
          </div>
        </Win>
      }
    >
      Send one file or a whole folder. The key sits after the “#” in the link, and whoever opens it decrypts in their
      browser with no account. Links expire after up to 90 days.
    </Card>
  );
}

/* 8. Quick search */
function SearchCard() {
  const [q, setQ] = useState("");
  const rows = useMemo(() => {
    const all = [...SAMPLE, ["doc", "lecture_notes.pdf", "18 MB"], ["doc", "tax_return_2025.pdf", "486 KB"]] as [string, string, string][];
    const t = q.trim().toLowerCase();
    return all.filter(([, n]) => !t || n.toLowerCase().includes(t)).slice(0, 4);
  }, [q]);
  const input = useRef<HTMLInputElement>(null);
  return (
    <Card
      icon="search"
      title="Quick search from anywhere"
      viz={
        <Win title="Quick search" right="⌃⌥O">
          <div className="mbody">
            <label className="vh" htmlFor="qs">Search your drive</label>
            <div className="field qs">
              <Ico id="search" />
              <input id="qs" ref={input} value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search your drive" autoComplete="off" spellCheck={false} />
            </div>
            <div aria-live="polite">
              {rows.length === 0 ? (
                <p className="kv" style={{ padding: "10px 6px" }}>No matches</p>
              ) : (
                rows.map(([k, n, s]) => (
                  <div className="lrow" key={n}>
                    <Ico id={k} />
                    <span className="n">{n}</span>
                    <span className="s">{s}</span>
                  </div>
                ))
              )}
            </div>
          </div>
        </Win>
      }
    >
      Press ⌃⌥O to search your drive from any app, without opening Finder first.
    </Card>
  );
}

export function Features() {
  return (
    <section className="tint" id="features">
      <div className="wrap">
        <div className="head">
          <h2>What the drive does in Finder</h2>
          <p className="lead">
            It sits in the Finder sidebar like any cloud drive, and the storage behind it is your own Google Drive.
            Every card below responds, so try them.
          </p>
        </div>
        <div className="fgrid">
          <DropCard />
          <EncryptCard />
          <StreamCard />
          <SpaceCard />
          <DeletedCard />
          <VersionsCard />
          <ShareCard />
          <SearchCard />
        </div>
      </div>
    </section>
  );
}
