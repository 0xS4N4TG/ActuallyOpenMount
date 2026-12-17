import type { Metadata } from "next";
import { SlimFooter } from "@/components/Footer";
import { BRAND, LINKS } from "@/brand";
import changelog from "@/changelog.json";

export const metadata: Metadata = {
  title: "Changelog",
  description: `What changed in each version of ${BRAND.name}, newest first.`,
};

// One entry per release, newest first. scripts/publish-appcast.sh reads the
// same file, so the site, the in-app update window and the release agree.
type Change = { type: "new" | "fixed" | "changed"; text: string };
type Release = { version: string; date: string; summary: string; changes: Change[] };
const RELEASES = changelog as Release[];

const TAG: Record<Change["type"], string> = { new: "New", fixed: "Fixed", changed: "Changed" };

const anchor = (v: string) => `v${v.replaceAll(".", "-")}`;
const day = (d: string) =>
  new Date(`${d}T12:00:00Z`).toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric", timeZone: "UTC" });

export default function Changelog() {
  return (
    <>
      <main id="main" className="doc">
        <div className="wrap">
          <div className="dochead">
            <p className="eyebrow">Changelog</p>
            <h1>What&apos;s new in {BRAND.name}</h1>
            <p className="lead">
              Every version, newest first. Since 0.1.4, {BRAND.name} tells you when an update is ready and installs it
              for you.
            </p>
          </div>

          <div className="docgrid">
            <nav className="toc" aria-label="Versions">
              <ol>
                {RELEASES.map((r) => (
                  <li key={r.version}>
                    <a href={`#${anchor(r.version)}`}>
                      <span>{r.version}</span>
                      {r.summary}
                    </a>
                  </li>
                ))}
              </ol>
            </nav>

            <article className="prose changelog">
              {RELEASES.map((r, i) => (
                <section id={anchor(r.version)} key={r.version}>
                  <div className="relhead">
                    <h2>{r.version}</h2>
                    {i === 0 ? <span className="reltag latest">Latest</span> : null}
                    <time dateTime={r.date}>{day(r.date)}</time>
                  </div>
                  <p className="relsum">{r.summary}</p>
                  <ul className="rellist">
                    {r.changes.map((c) => (
                      <li key={c.text}>
                        <span className={`reltag ${c.type}`}>{TAG[c.type]}</span>
                        <span>{c.text}</span>
                      </li>
                    ))}
                  </ul>
                  <p className="reldl">
                    <a href={`${LINKS.releases}/tag/v${r.version}`}>Release on GitHub</a>
                  </p>
                </section>
              ))}
            </article>
          </div>
        </div>
      </main>
      <SlimFooter />
    </>
  );
}
