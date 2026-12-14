// The user's pastel meadow painting, shown inside the "film" frames.
// Two sizes via srcset; the parent (.film) supplies the rounded corners and crop.
export function Meadow({ eager = false }: { eager?: boolean }) {
  return (
    // eslint-disable-next-line @next/next/no-img-element
    <img
      className="meadow"
      src="/art/meadow-800.jpg"
      srcSet="/art/meadow-800.jpg 800w, /art/meadow.jpg 1600w"
      sizes="(max-width: 700px) 90vw, 560px"
      width={1600}
      height={904}
      alt=""
      loading={eager ? "eager" : "lazy"}
      decoding="async"
    />
  );
}
