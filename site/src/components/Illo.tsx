// Hand-drawn illustration from /public/illustrations. Decorative, so alt is empty.
export function Illo({ name, size, className }: { name: string; size: number; className?: string }) {
  return (
    // eslint-disable-next-line @next/next/no-img-element
    <img className={className ? "illo " + className : "illo"} src={`/illustrations/${name}.svg`} width={size} height={size} alt="" loading="lazy" decoding="async" />
  );
}
