import type { Metadata } from "next";
import { SlimFooter } from "@/components/Footer";
import ShareClient from "@/components/ShareClient";
import { BRAND } from "@/brand";

// The link's key is in the #fragment. Nothing on this page may leak the URL:
// no referrer, no analytics, no third-party requests (fonts are self-hosted).
export const metadata: Metadata = {
  title: `Shared with ${BRAND.name}`,
  description: `An encrypted file shared with ${BRAND.name}. It's decrypted in your browser.`,
  referrer: "no-referrer",
  robots: { index: false, follow: false },
};

export default function SharePage() {
  return (
    <>
      <div className="wrap sharewrap">
        <ShareClient />
      </div>
      <SlimFooter />
    </>
  );
}
