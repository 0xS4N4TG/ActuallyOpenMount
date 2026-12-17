import { APP_BUNDLE, BRAND, LINKS, REQUIREMENTS } from "@/brand";
import { Ico } from "../Icons";

const FAQ: [string, string][] = [
  [
    "Can my cloud provider read my files?",
    "No. Contents and names are encrypted on your Mac before they upload. Google or Cloudflare stores the encrypted copy and can see approximate sizes and when files change, but not what they are or what they are called.",
  ],
  [
    "Is it really free?",
    "Yes. The app is open source under the GPL-3.0 license, with no paid plan and no account with us. Storage comes from your own cloud account. Google Drive has 15 GB free, Cloudflare R2 and Backblaze B2 have 10 GB free, and Dropbox has 2 GB free.",
  ],
  [
    "Which clouds can I use?",
    "Google Drive, Dropbox, Cloudflare R2 and Backblaze B2 (a private bucket of your own). More providers are on the way.",
  ],
  [
    "Do Recently Deleted and file versions work outside Google Drive?",
    "Recently Deleted works everywhere. On R2, B2 and Dropbox, deleted files wait, still encrypted, in a folder inside your own storage for 30 days, then they're removed. Version history and share links are Google Drive only for now.",
  ],
  [
    "What if I lose my Mac?",
    "Your files are in your own cloud. On a new Mac, install the app, connect the same Google Drive, Dropbox or bucket and type your password.",
  ],
  [
    "What if I forget my password?",
    "Use your recovery key to get back in and choose a new password. If you lose both, nobody can decrypt your files, including us.",
  ],
  [
    "Why does macOS ask me before it opens?",
    `The app isn't notarized by Apple. Run xattr -dr com.apple.quarantine /Applications/${APP_BUNDLE} in Terminal, or use Open Anyway in System Settings → Privacy & Security. You only need one of them, once.`,
  ],
  [
    "Can it see the rest of my storage?",
    "No. With Google Drive it uses the drive.file and drive.appdata permissions, so it can only see files it created, and your existing Drive files don't appear in the encrypted drive. With Cloudflare R2 it gets a key limited to the one bucket you choose, renewed every 8 hours. With Backblaze B2 you give it a key for one bucket, and with Dropbox it sees only its own app folder.",
  ],
  [
    "Can I open my files in Google Drive, the Cloudflare dashboard or on my phone?",
    "You'll see encrypted files with scrambled names. To read them, open them through the app on your Mac, or send yourself a share link.",
  ],
  [
    "Does it fill up my Mac?",
    "Files take no space until you open them. Keep Downloaded holds a file on your Mac, and Remove Download frees the space again.",
  ],
  [
    "How do share links work?",
    "Share links use Google Drive for now. Sharing makes a separate encrypted copy in your Drive. The link carries its key after the “#”, which browsers never send to a server, so the recipient decrypts in their browser with no account. A link can be for one file or a folder (downloaded as a .zip) and expires after 7 days.",
  ],
  [
    "Does the app collect anything?",
    `No. ${BRAND.name} has no analytics, tracking, ads or crash reporting, and it talks only to your cloud provider. Share links add one small function on our site, described in the privacy policy.`,
  ],
  [
    "Which Macs does it run on?",
    `${REQUIREMENTS}. It looks best on macOS 26.`,
  ],
];

export function Faq() {
  return (
    <section className="tint" id="faq">
      <div className="wrap faqgrid">
        <div>
          <h2>Questions about keys, space and your cloud</h2>
          <p className="lead">Short answers here. For anything else, open an issue on GitHub.</p>
          <a className="more tlink" href={LINKS.issues}>
            Ask on GitHub
            <Ico id="arrow" />
          </a>
        </div>
        <div>
          {FAQ.map(([q, a], i) => (
            <details key={q} open={i === 0}>
              <summary>
                <span className="q">{String(i + 1).padStart(2, "0")}</span>
                <span>{q}</span>
              </summary>
              <p>{a}</p>
            </details>
          ))}
        </div>
      </div>
    </section>
  );
}
