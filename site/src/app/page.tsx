import { Close } from "@/components/landing/Close";
import { Compare } from "@/components/landing/Compare";
import { Download } from "@/components/landing/Download";
import { Faq } from "@/components/landing/Faq";
import { Features } from "@/components/landing/Features";
import { Free } from "@/components/landing/Free";
import { Hero } from "@/components/landing/Hero";
import { MacFacts } from "@/components/landing/MacFacts";
import { Pipeline } from "@/components/landing/Pipeline";
import { Providers } from "@/components/landing/Providers";
import { Pricing } from "@/components/landing/Pricing";
import { PrivacySection } from "@/components/landing/PrivacySection";
import { Setup } from "@/components/landing/Setup";
import { Statement } from "@/components/landing/Statement";
import { FullFooter } from "@/components/Footer";

export default function Home() {
  return (
    <>
      <main id="main">
        <Hero />
        <Statement />
        <PrivacySection />
        <Features />
        <Setup />
        <Pipeline />
        <Compare />
        <Providers />
        <MacFacts />
        <Free />
        <Pricing />
        <Faq />
        <Download />
        <Close />
      </main>
      <FullFooter />
    </>
  );
}
