// The one place the product name, domain and repo live. A rename is a
// one-line change here; every page, title and meta tag reads from it.
export const BRAND = {
  name: "Lockling",
  domain: "actuallyopenmount.space",
  repo: "https://github.com/0xS4N4TG/ActuallyOpenMount",
  // The app's folder in My Drive keeps its original name so existing
  // drives keep working after the rename.
  driveFolder: "Sealdrive",
} as const;

export const LINKS = {
  repo: BRAND.repo,
  download: `${BRAND.repo}/releases/latest`,
  issues: `${BRAND.repo}/issues`,
  author: "https://x.com/0xS4N4TG",
} as const;

export const REQUIREMENTS = "macOS 13 or later";
export const APP_BUNDLE = `${BRAND.name}.app`;
export const SITE_URL = `https://${BRAND.domain}`;
