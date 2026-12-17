import { BRAND } from "@/brand";
import { Logo } from "../Logo";
import { CloudflareIcon } from "../CloudflareIcon";
import { BackblazeIcon, DropboxIcon } from "../ProviderIcons";
import { CycleWord } from "../CycleWord";
import { DriveIcon } from "../DriveIcon";

const ROWS: [string, string, string][] = [
  ["Your files", "Readable, and they open in any app", "Encrypted. Unreadable without your key"],
  ["File names", "Readable in Finder", "Encrypted too"],
  ["Sizes and dates", "Shown as usual", "Your cloud can see approximate sizes and when files change"],
  ["Your key", "Kept in your Mac's login keychain", "Only a copy locked with your password and your recovery key"],
  ["Rest of your storage", "Left alone", "Out of reach: only files the app created, or the one bucket you pick"],
];

export function Compare() {
  return (
    <section id="compare">
      <div className="wrap">
        <div className="head stack">
          <h2 className="wide">
            What your Mac sees, and what{" "}
            <CycleWord words={["Google", "Dropbox", "Cloudflare", "Backblaze"]} label="your cloud provider" still="your cloud" />{" "}
            sees
          </h2>
          <p className="lead">Both sides hold your files. Only your Mac can read them.</p>
        </div>
        <div className="tablewrap">
          <table>
            <thead>
              <tr>
                <th scope="col"><span className="vh">Question</span></th>
                <th scope="col" className="us">
                  <span className="th-us"><Logo size={22} />On your Mac, in {BRAND.name}</span>
                </th>
                <th scope="col">
                  <span className="th-them"><DriveIcon width={20} /><DropboxIcon width={20} /><CloudflareIcon width={22} /><BackblazeIcon width={18} />In your cloud</span>
                </th>
              </tr>
            </thead>
            <tbody>
              {ROWS.map(([q, a, b]) => (
                <tr key={q}>
                  <th scope="row">{q}</th>
                  <td className="us" data-l="On your Mac">{a}</td>
                  <td className="them" data-l="In your cloud">{b}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <p className="foot">{BRAND.name} isn&apos;t made by or affiliated with Google, Cloudflare or Apple.</p>
      </div>
    </section>
  );
}
