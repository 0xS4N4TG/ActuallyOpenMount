import { BRAND, LINKS } from "@/brand";
import { Ico } from "../Icons";

// A joke pricing section: three tiers, one price, identical features.
const FEATURES = [
  "End-to-end encryption on your Mac",
  "Storage is whatever your own cloud has",
  "Expiring share links on Google Drive",
  "Finder integration",
];

const PLANS: { name: string; blurb: string; was: string; popular?: boolean }[] = [
  { name: "Plus", blurb: "For documents, photos and a few projects.", was: "$9" },
  { name: "Pro", blurb: "For bigger libraries and a few shared folders.", was: "$19", popular: true },
  { name: "Max", blurb: "For video, big archives and several machines.", was: "$49" },
];

export function Pricing() {
  return (
    <section id="pricing">
      <div className="wrap">
        <div className="head">
          <h2>Pricing</h2>
          <p className="lead">Pick a plan. They all cost the same.</p>
        </div>
        <div className="plans">
          {PLANS.map((p) => (
            <div key={p.name} className={"card plan" + (p.popular ? " pop" : "")}>
              {p.popular && <span className="popbadge">Most popular</span>}
              <h3>{p.name}</h3>
              <p className="blurb">{p.blurb}</p>
              <div className="pr">
                <s aria-label={"was " + p.was}>{p.was}</s>
                <b>$0</b>
              </div>
              <p className="per">/month, forever</p>
              <ul>
                {FEATURES.map((f) => (
                  <li key={f}>
                    <Ico id="check" />
                    {f}
                  </li>
                ))}
              </ul>
              <a className={"btn " + (p.popular ? "primary" : "second")} href={LINKS.download}>
                Download
              </a>
            </div>
          ))}
        </div>
        <p className="plannote">All plans are free. Storage comes from your own Google Drive, Dropbox, Cloudflare R2 or Backblaze B2. If {BRAND.name} helps you, you can <a href={LINKS.coffee}>buy me a coffee</a>.</p>
      </div>
    </section>
  );
}
