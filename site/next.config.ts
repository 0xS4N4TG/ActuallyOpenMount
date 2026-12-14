import type { NextConfig } from "next";

const config: NextConfig = {
  output: "export", // static files in out/, no server
  trailingSlash: false, // /s -> s.html, /privacy -> privacy.html
  images: { unoptimized: true },
  reactStrictMode: true,
  poweredByHeader: false,
};

export default config;
