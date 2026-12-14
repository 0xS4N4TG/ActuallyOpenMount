/* eslint-disable @next/next/no-img-element */
// The app icon, used wherever the reference draws its logo mark.
export function Logo({ size = 30, className, style }: { size?: number; className?: string; style?: React.CSSProperties }) {
  return <img src="/icon.png" alt="" width={size} height={size} className={className} style={{ borderRadius: size * 0.225, ...style }} />;
}
