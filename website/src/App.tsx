import { Download } from "./components/Download";
import { FAQ } from "./components/FAQ";
import { Facts } from "./components/Facts";
import { FeatureGrid } from "./components/FeatureGrid";
import { Footer } from "./components/Footer";
import { Header } from "./components/Header";
import { Hero } from "./components/Hero";
import { Highlights } from "./components/Highlights";
import { OpenSource } from "./components/OpenSource";
import { SelfHost } from "./components/SelfHost";
import { useLatestRelease } from "./hooks/useLatestRelease";
import { useTheme } from "./hooks/useTheme";

export default function App() {
  const { theme, toggle } = useTheme();
  // Fetched once and shared; the page works fully even if GitHub's API is unreachable.
  const releaseState = useLatestRelease();

  return (
    <>
      <a
        href="#main"
        className="sr-only z-50 rounded-lg bg-brand px-4 py-2 font-semibold text-brand-deep focus:not-sr-only focus:fixed focus:top-3 focus:left-3"
      >
        Skip to content
      </a>
      <Header theme={theme} onToggleTheme={toggle} />
      <main id="main">
        <Hero releaseState={releaseState} />
        <Facts />
        <Highlights />
        <FeatureGrid />
        <OpenSource />
        <Download releaseState={releaseState} />
        <SelfHost />
        <FAQ />
      </main>
      <Footer />
    </>
  );
}
