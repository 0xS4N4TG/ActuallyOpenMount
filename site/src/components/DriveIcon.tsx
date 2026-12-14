import { useId } from "react";

// The Google Drive glyph, each copy with its own gradient ids.
export function DriveIcon({ width }: { width: number | string }) {
  const k = useId().replace(/:/g, "");
  return (
    <svg viewBox="0 0 256 238" aria-hidden="true" style={{ width, height: "auto" }}>
      <defs>
        <clipPath id={`${k}c`}>
          <path d="M77.3 29.27c22.53-39.03 78.86-39.03 101.4 0l69.37 120.16c22.53 39.03-5.63 87.81-50.7 87.81H58.63c-45.06 0-73.23-48.78-50.7-87.81z" />
        </clipPath>
        <linearGradient id={`${k}a`} x1="86.92%" y1="94.29%" x2="7.63%" y2="45.95%">
          <stop offset="9%" stopColor="#FFE921" />
          <stop offset="100%" stopColor="#FEC700" />
        </linearGradient>
        <linearGradient id={`${k}b`} x1="99.54%" y1="93.9%" x2="23.44%" y2="54.03%">
          <stop offset="15%" stopColor="#A9A8FF" />
          <stop offset="33%" stopColor="#6D97FF" />
          <stop offset="48%" stopColor="#3186FF" />
        </linearGradient>
        <linearGradient id={`${k}g`} x1="87.13%" y1="51.52%" x2="-.64%" y2="93.08%">
          <stop offset="55%" stopColor="#0EBC5F" />
          <stop offset="85%" stopColor="#78C9FF" />
        </linearGradient>
      </defs>
      <g clipPath={`url(#${k}c)`}>
        <g transform="translate(-42.87 -58.67)">
          <polygon fill={`url(#${k}a)`} points="341.72 295.94 200.17 295.94 170.87 245.2 241.65 122.61" />
          <polygon fill={`url(#${k}b)`} points="0 295.92 100.07 122.59 70.79 173.32 129.36 173.32 200.14 295.91 0 295.91" />
          <polygon fill={`url(#${k}g)`} points="170.88 0 241.66 122.6 212.38 173.33 70.81 173.33" />
        </g>
      </g>
    </svg>
  );
}
