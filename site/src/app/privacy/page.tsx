import type { Metadata } from "next";
import { SlimFooter } from "@/components/Footer";
import { BRAND, LINKS } from "@/brand";

export const metadata: Metadata = {
  title: "Privacy policy",
  description: `How ${BRAND.name} handles your data and your Google or Cloudflare account.`,
};

const SECTIONS = [
  ["google-data", "Data from your Google account"],
  ["r2-data", "Data from your Cloudflare account"],
  ["b2-data", "Data from your Backblaze account"],
  ["dropbox-data", "Data from your Dropbox account"],
  ["use", "How the data is used"],
  ["where", "Where the data goes"],
  ["google-sees", "What Google can still see"],
  ["share-links", "Share links"],
  ["sharing", "Sharing your data"],
  ["deleting", "Keeping and deleting your data"],
  ["limited-use", "Google API Services User Data Policy"],
  ["changes", "Changes"],
  ["contact", "Contact"],
] as const;

export default function Privacy() {
  const n = BRAND.name;
  return (
    <>
      <main id="main" className="doc">
        <div className="wrap">
          <div className="dochead">
            <p className="eyebrow">Privacy policy</p>
            <h1>How {n} treats your data</h1>
            <p className="lead">Last updated 17 December 2026</p>
          </div>

          <div className="docgrid">
            <nav className="toc" aria-label="On this page">
              <ol>
                {SECTIONS.map(([id, label], i) => (
                  <li key={id}>
                    <a href={`#${id}`}>
                      <span>{String(i + 1).padStart(2, "0")}</span>
                      {label}
                    </a>
                  </li>
                ))}
              </ol>
            </nav>

            <article className="prose">
              <p>
                {n} is a Mac app that keeps an encrypted drive in your own cloud storage: Google Drive, Cloudflare R2, Backblaze B2 or Dropbox. This page explains what data{" "}
                {n} uses, where it goes and who can see it.
              </p>
              <div className="callout">
                <b>In short:</b> the app has no servers for your files. It doesn&apos;t collect, sell or share your data.
                Your files are encrypted on your Mac and stored in your own Google Drive, Dropbox or storage bucket, and nobody else, including
                the developer, can read them. The one thing we run is a small function that makes share links expire,
                used only if you create a share link and described under <a href="#share-links">Share links</a>. It
                never sees your files.
              </div>

              <section id="google-data">
                <h2>Data from your Google account</h2>
                <p>When you sign in with Google, {n} asks for two permissions:</p>
                <ul>
                  <li>
                    <code>https://www.googleapis.com/auth/drive.file</code>: to create, read, update, move to the bin
                    and restore the encrypted files that {n} itself makes in the <code>{BRAND.driveFolder}</code> folder of your Drive,
                    and to list and restore their earlier versions. {n} can&apos;t see files it didn&apos;t create.
                  </li>
                  <li>
                    <code>https://www.googleapis.com/auth/drive.appdata</code>: to keep one file,{" "}
                    <code>vault.json</code>, in Drive&apos;s hidden app folder. It holds your encryption key, locked
                    with your password and with your recovery key.
                  </li>
                </ul>
                <p>
                  {n} also reads basic account details that Google returns with these permissions: your name, email
                  address, Drive account ID and storage usage. It uses them only on your Mac, to show which account is
                  signed in and how much space is free, and to tie your recovery key to your account.
                </p>
              </section>

              <section id="r2-data">
                <h2>Data from your Cloudflare account</h2>
                <p>
                  This section applies only if you connect Cloudflare R2. {n} signs you in with Cloudflare (OAuth with
                  PKCE, so there is no client secret in the app) and asks for these permissions:
                </p>
                <ul>
                  <li>read and write access to R2 objects: to create, read, update and delete the encrypted files in the bucket you pick;</li>
                  <li>the R2 bucket list: so you can choose which bucket to use;</li>
                  <li>read access to your account settings: to find your account and show which one is connected;</li>
                  <li>
                    permission to create short-lived API tokens limited to a bucket: {n} uses it to create a token that
                    is valid for 8 hours and can reach only the one bucket you pick, and renews it as it expires.
                  </li>
                </ul>
                <p>
                  Your Cloudflare sign-in tokens are kept in your Mac&apos;s login keychain. {n} revokes the tokens it
                  made when you sign out or quit the app. Your file contents and file names are encrypted on your Mac
                  before upload, and your Mac talks directly to Cloudflare, so your files never pass through the
                  developer.
                </p>
                <h3>What Cloudflare can still see</h3>
                <p>
                  Cloudflare sees encrypted objects, their sizes and when they change, and nothing else. It
                  can&apos;t see file contents or names. Cloudflare&apos;s own{" "}
                  <a href="https://www.cloudflare.com/privacypolicy/">privacy policy</a> covers the data Cloudflare
                  stores.
                </p>
              </section>

              <section id="b2-data">
                <h2>Data from your Backblaze account</h2>
                <p>
                  This section applies only if you connect Backblaze B2. You make an application key in Backblaze,
                  ideally limited to one private bucket, and paste it into {n}. {n} checks with Backblaze that the key
                  can list, read, write and delete files, and uses it only for the encrypted files in that bucket.
                </p>
                <p>
                  The key ID, the application key and the bucket name are kept in your Mac&apos;s login keychain and
                  sent only to Backblaze. To stop {n} using the key, delete it in Backblaze, or sign out in {n} and then
                  delete it.
                </p>
                <h3>What Backblaze can still see</h3>
                <p>
                  Backblaze sees encrypted files, their sizes and when they change. It can&apos;t see file contents or
                  names. Backblaze&apos;s own <a href="https://www.backblaze.com/company/policy/privacy">privacy policy</a>{" "}
                  covers the data Backblaze stores.
                </p>
              </section>

              <section id="dropbox-data">
                <h2>Data from your Dropbox account</h2>
                <p>
                  This section applies only if you connect Dropbox. {n} signs you in with Dropbox (OAuth with PKCE, so
                  there is no app secret in the app) as an app-folder app: it can see only <code>Apps/{n}</code> in your
                  Dropbox, never your other files. It asks for these permissions:
                </p>
                <ul>
                  <li>read and write file contents and file details: to create, read, update and delete the encrypted files in its own folder;</li>
                  <li>basic account details: to show which account is connected and how much space is free.</li>
                </ul>
                <p>
                  Your Dropbox sign-in tokens are kept in your Mac&apos;s login keychain. Dropbox keeps its own history
                  of changed and deleted files for a while, depending on your plan. Everything in that history is
                  encrypted too.
                </p>
                <h3>What Dropbox can still see</h3>
                <p>
                  Dropbox sees encrypted files, their sizes and when they change. It can&apos;t see file contents or
                  names. Dropbox&apos;s own <a href="https://www.dropbox.com/privacy">privacy policy</a> covers the data
                  Dropbox stores.
                </p>
              </section>

              <section id="use">
                <h2>How the data is used</h2>
                <p>
                  {n} uses data from your cloud account only to store, show, sync and restore your own encrypted files. It doesn&apos;t
                  use that data for advertising, doesn&apos;t use it to train AI or machine learning models, and
                  doesn&apos;t let anyone read it.
                </p>
              </section>

              <section id="where">
                <h2>Where the data goes</h2>
                <ul>
                  <li>
                    Your Mac talks directly to Google&apos;s servers (<code>googleapis.com</code>), or to Cloudflare&apos;s, Backblaze&apos;s or Dropbox&apos;s if you use one of those, so your files
                    never pass through the developer. The only other server it contacts is the share-link expiry
                    function, and only when you create or turn off a share link (see{" "}
                    <a href="#share-links">Share links</a>).
                  </li>
                  <li>File contents and file names are encrypted on your Mac before upload. Your cloud provider stores only encrypted data.</li>
                  <li>Your sign-in tokens and encryption key are kept in your Mac&apos;s login keychain.</li>
                  <li>{n} has no analytics, tracking, ads or crash reporting.</li>
                </ul>
              </section>

              <section id="google-sees">
                <h2>What Google can still see</h2>
                <p>
                  Google can&apos;t see your file contents or names. It can see how many encrypted files you have,
                  their approximate sizes, when they change, and that you use {n}. Google&apos;s own{" "}
                  <a href="https://policies.google.com/privacy">privacy policy</a> covers the data Google stores.
                </p>
              </section>

              <section id="share-links">
                <h2>Share links</h2>
                <p>
                  Share links are optional and currently work with Google Drive only. You only create one when you choose to share a file or a folder. Here is
                  exactly what happens.
                </p>
                <h3>What the link contains</h3>
                <p>
                  Sharing makes a separate encrypted copy of the file (or of the folder, as a .zip) in your own Google
                  Drive, sealed with a fresh random key used for nothing else. It is not the key of your drive. The
                  link points to that copy and, after the <code>#</code>, carries the Drive file ID, a random share ID
                  and one half of that key. Browsers never send the part after the <code>#</code> to any server, and
                  the recipient&apos;s browser decrypts the file with no account and no app.
                </p>
                <h3>Who can read the copy</h3>
                <p>
                  The encrypted copy is stored in the sharer&apos;s Drive, not ours. Anyone who has the full link can
                  download and decrypt it until the link expires (after 7 days) or you turn it off. Treat a
                  link like the file itself. The copy is still encrypted, so someone without the key can&apos;t read
                  it.
                </p>
                <h3>The expiry function</h3>
                <p>
                  To make expiry work even when your Mac is off, a small function (a Cloudflare Worker with a small
                  database) on our site keeps the other half of the key. When someone opens a link, their browser asks
                  the function for that half, and the function hands it over only until the expiry time. After that
                  it answers that the link has expired, and the link no longer opens, because the half in the link
                  can&apos;t decrypt anything on its own.
                </p>
                <p>For each share link, the function stores exactly four things:</p>
                <ul>
                  <li>the random share ID (not the Drive file ID, and not your file&apos;s name);</li>
                  <li>half of the share&apos;s key;</li>
                  <li>the expiry time;</li>
                  <li>
                    a hash (SHA-256) of a random token that stays on your Mac. The token lets your Mac turn the link
                    off early; the hash can&apos;t be turned back into the token.
                  </li>
                </ul>
                <p>
                  It never sees your files, their names or contents, the Drive file ID, your Google account, or the
                  other half of the key. It deletes an entry when you turn the link off, and removes expired entries
                  within a day or so. Like any web host, Cloudflare handles ordinary request data, such as the IP
                  address, when a share page or this function is loaded, and keeps its own request logs. We
                  don&apos;t use that for advertising or tracking.
                </p>
                <p>
                  If the function can&apos;t be reached when you create a link, {n} still makes the link, but with
                  the whole key in it and no expiry function involved. Such a link stops working only when your Mac
                  deletes the copy from your Drive at the expiry time, which needs {n} to be running.
                </p>
              </section>

              <section id="sharing">
                <h2>Sharing your data</h2>
                <p>{n} doesn&apos;t share, sell or transfer your data to anyone.</p>
              </section>

              <section id="deleting">
                <h2>Keeping and deleting your data</h2>
                <p>Your data stays in your own Google Drive, Dropbox or bucket until you delete it. To remove everything from Google Drive:</p>
                <ul>
                  <li>delete the <code>{BRAND.driveFolder}</code> folder from your Google Drive;</li>
                  <li>
                    remove {n}&apos;s hidden app data in Google Drive under Settings → Manage apps → {n} → Delete
                    hidden app data;
                  </li>
                  <li>
                    remove {n}&apos;s access at{" "}
                    <a href="https://myaccount.google.com/permissions">myaccount.google.com/permissions</a>;
                  </li>
                  <li>delete the app from your Mac.</li>
                </ul>
                <p>To remove everything from Cloudflare R2:</p>
                <ul>
                  <li>delete the encrypted objects from the bucket you used, including the <code>trash</code> folder of Recently Deleted files;</li>
                  <li>sign out of {n}, which revokes the tokens it made;</li>
                  <li>delete the app from your Mac.</li>
                </ul>
                <p>To remove everything from Backblaze B2:</p>
                <ul>
                  <li>delete the encrypted files from the bucket you used, including the <code>trash</code> folder;</li>
                  <li>sign out of {n}, then delete the application key in Backblaze;</li>
                  <li>delete the app from your Mac.</li>
                </ul>
                <p>To remove everything from Dropbox:</p>
                <ul>
                  <li>delete the <code>Apps/{n}</code> folder from your Dropbox;</li>
                  <li>
                    sign out of {n}, and remove its access under Settings → Connected apps on{" "}
                    <a href="https://www.dropbox.com/account/connected_apps">dropbox.com</a>;
                  </li>
                  <li>delete the app from your Mac.</li>
                </ul>
              </section>

              <section id="limited-use">
                <h2>Google API Services User Data Policy</h2>
                <p>
                  {n}&apos;s use and transfer to any other app of information received from Google APIs will adhere to
                  the{" "}
                  <a href="https://developers.google.com/terms/api-services-user-data-policy">
                    Google API Services User Data Policy
                  </a>
                  , including the Limited Use requirements.
                </p>
              </section>

              <section id="changes">
                <h2>Changes</h2>
                <p>If this policy changes, the new version will be posted on this page with a new date.</p>
              </section>

              <section id="contact">
                <h2>Contact</h2>
                <p>
                  Questions about privacy: open an issue at <a href={LINKS.issues}>github.com/0xS4N4TG/lockling/issues</a>.
                </p>
              </section>
            </article>
          </div>
        </div>
      </main>
      <SlimFooter />
    </>
  );
}
