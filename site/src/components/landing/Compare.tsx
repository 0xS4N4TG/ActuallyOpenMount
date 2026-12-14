import { BRAND } from "@/brand";
import { Logo } from "../Logo";
import { DriveIcon } from "../DriveIcon";

const ROWS: [string, string, string][] = [
  ["Your files", "Readable, and they open in any app", "Encrypted. Unreadable without your key"],
  ["File names", "Readable in Finder", "Encrypted too"],
  ["Sizes and dates", "Shown as usual", "Google can see approximate sizes and when files change"],
  ["Your key", "Kept in your Mac's login keychain", "Only a copy locked with your password and your recovery key"],
  ["Rest of your Drive", "Left alone", "Out of reach: the app only sees files it created"],
];

export function Compare() {
  return (
    <section id="compare">
      <div className="wrap">
        <div className="head">
          <h2>What your Mac sees, and what Google sees</h2>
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
                  <span className="th-them"><DriveIcon width={22} />In Google Drive</span>
                </th>
              </tr>
            </thead>
            <tbody>
              {ROWS.map(([q, a, b]) => (
                <tr key={q}>
                  <th scope="row">{q}</th>
                  <td className="us" data-l="On your Mac">{a}</td>
                  <td className="them" data-l="In Google Drive">{b}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <p className="foot">{BRAND.name} isn&apos;t made by or affiliated with Google or Apple.</p>
      </div>
    </section>
  );
}
