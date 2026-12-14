// SVG symbol sprite from the design reference. Render <Sprite /> once in the
// root layout, then draw any glyph with <Ico id="lock" />.
export function Sprite() {
  return (
    <svg width="0" height="0" style={{ position: "absolute", overflow: "hidden" }} aria-hidden="true" focusable="false">
      <symbol id="apple" viewBox="0 0 256 315"><path fill="currentColor" d="M213.8 167c.4 47.6 41.7 63.4 42.2 63.6-.4 1.1-6.6 22.6-21.8 44.7-13.1 19.2-26.7 38.2-48.1 38.6-21.1.4-27.8-12.5-51.9-12.5-24.1 0-31.6 12.1-51.5 12.9-20.7.8-36.4-20.7-49.6-39.8-27-39-47.6-110.3-19.9-158.4 13.8-23.9 38.4-39 65.1-39.4 20.3-.4 39.5 13.7 51.9 13.7 12.4 0 35.7-16.9 60.2-14.4 10.2.4 39 4.1 57.5 31.2-1.5.9-34.3 20-34 59.8M174.2 50.2c11-13.3 18.4-31.8 16.4-50.2-15.8.6-35 10.5-46.3 23.8-10.2 11.8-19.1 30.6-16.7 48.6 17.6 1.4 35.6-8.9 46.6-22.2"/></symbol>
      <symbol id="gh" viewBox="0 0 16 16"><path fill="currentColor" d="M8 .2a8 8 0 0 0-2.5 15.6c.4 0 .5-.2.5-.4v-1.5c-2.2.5-2.7-1-2.7-1-.4-.9-.9-1.2-.9-1.2-.7-.5.1-.5.1-.5.8.1 1.2.8 1.2.8.7 1.3 1.9.9 2.4.7 0-.5.3-.9.5-1.1-1.8-.2-3.6-.9-3.6-4 0-.9.3-1.6.8-2.1-.1-.2-.4-1 .1-2.1 0 0 .7-.2 2.2.8a7.4 7.4 0 0 1 4 0c1.5-1 2.2-.8 2.2-.8.4 1.1.2 1.9.1 2.1.5.6.8 1.3.8 2.1 0 3.1-1.9 3.8-3.6 4 .3.3.6.8.6 1.5v2.2c0 .2.1.5.6.4A8 8 0 0 0 8 .2z"/></symbol>
      <symbol id="dl" viewBox="0 0 16 16"><path d="M8 2v8m0 0L4.8 6.8M8 10l3.2-3.2M3 13.5h10" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round"/></symbol>
      <symbol id="arrow" viewBox="0 0 16 16"><path d="M3 8h10m0 0L9 4m4 4l-4 4" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round"/></symbol>
      <symbol id="lock" viewBox="0 0 20 20"><rect x="4" y="8.5" width="12" height="9" rx="2.2" fill="none" stroke="currentColor" strokeWidth="1.6"/><path d="M6.8 8.5V6.2a3.2 3.2 0 0 1 6.4 0v2.3" fill="none" stroke="currentColor" strokeWidth="1.6"/></symbol>
      <symbol id="key" viewBox="0 0 20 20"><circle cx="7" cy="10" r="3.6" fill="none" stroke="currentColor" strokeWidth="1.6"/><path d="M10.6 10H17m-2.2 0v2.6M12.6 10v2" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round"/></symbol>
      <symbol id="folder" viewBox="0 0 24 24"><path d="M2.5 6.5c0-1.1.9-2 2-2h4.6l2 2h8.4c1.1 0 2 .9 2 2v9c0 1.1-.9 2-2 2h-15c-1.1 0-2-.9-2-2z" fill="#6f95c0"/><path d="M2.5 9c0-1.1.9-2 2-2h15c1.1 0 2 .9 2 2v8.5c0 1.1-.9 2-2 2h-15c-1.1 0-2-.9-2-2z" fill="#9ec0e2"/></symbol>
      <symbol id="doc" viewBox="0 0 24 24"><path d="M6 2.5h8l4.5 4.5v13a1.5 1.5 0 0 1-1.5 1.5H6A1.5 1.5 0 0 1 4.5 20V4A1.5 1.5 0 0 1 6 2.5z" fill="#fff" stroke="#9a9a9a" strokeWidth="1.2"/><path d="M14 2.5V7h4.5" fill="none" stroke="#9a9a9a" strokeWidth="1.2"/></symbol>
      <symbol id="vid" viewBox="0 0 24 24"><rect x="2.5" y="5" width="19" height="14" rx="2.5" fill="#4f7aa8"/><path d="M2.5 13h19v3.5a2.5 2.5 0 0 1-2.5 2.5H5a2.5 2.5 0 0 1-2.5-2.5z" fill="#2f4a66"/><circle cx="15" cy="9.5" r="2" fill="#ffd29a"/></symbol>
      <symbol id="blob" viewBox="0 0 24 24"><rect x="3.5" y="3.5" width="17" height="17" rx="3.5" fill="#f3f3f3" stroke="#b5b5b5" strokeWidth="1.2"/><path d="M8 9h2m2 0h4M8 12h5m2 0h1M8 15h1.5m2 0h4.5" stroke="#9a9a9a" strokeWidth="1.4" strokeLinecap="round"/></symbol>
      <symbol id="disk" viewBox="0 0 20 20"><rect x="2.5" y="5.5" width="15" height="9" rx="2.2" fill="none" stroke="currentColor" strokeWidth="1.5"/><circle cx="14.2" cy="10" r=".9" fill="currentColor"/></symbol>
      <symbol id="clock" viewBox="0 0 20 20"><circle cx="10" cy="10" r="7" fill="none" stroke="currentColor" strokeWidth="1.5"/><path d="M10 6v4.3l2.8 1.7" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round"/></symbol>
      <symbol id="spark" viewBox="0 0 20 20"><path d="M10 2.5l1.8 4.6 4.7 1.4-4.7 1.5L10 14.6l-1.8-4.6-4.7-1.5 4.7-1.4z" fill="currentColor"/></symbol>
      <symbol id="check" viewBox="0 0 12 12"><path d="M2.5 6.2l2.3 2.3 4.7-5" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round"/></symbol>
      <symbol id="x" viewBox="0 0 12 12"><path d="M3.5 3.5l5 5m0-5l-5 5" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round"/></symbol>
      <symbol id="finder" viewBox="0 0 24 24"><rect x="3" y="3" width="18" height="18" rx="4.5" fill="#cfe6ff" stroke="#2b6cb0" strokeWidth="1.4"/><path d="M12 3v18" stroke="#2b6cb0" strokeWidth="1.4"/><path d="M7.5 9v1.5M16.5 9v1.5M8 15.5c2.5 1.6 5.5 1.6 8 0" fill="none" stroke="#232323" strokeWidth="1.6" strokeLinecap="round"/></symbol>
      <symbol id="box" viewBox="0 0 24 24"><path d="M4 7.5L12 3l8 4.5v9L12 21l-8-4.5z M4 7.5l8 4.5 8-4.5M12 12v9" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinejoin="round"/></symbol>
      <symbol id="layers" viewBox="0 0 24 24"><path d="M12 3l9 5-9 5-9-5z M3 12.5l9 5 9-5M3 16.5l9 5 9-5" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinejoin="round"/></symbol>
      <symbol id="pause" viewBox="0 0 14 14"><path d="M4.5 3v8M9.5 3v8" stroke="currentColor" strokeWidth="2" strokeLinecap="round"/></symbol>
      <symbol id="play" viewBox="0 0 14 14"><path d="M4.5 2.8v8.4L11 7z" fill="currentColor"/></symbol>
      <symbol id="undo" viewBox="0 0 16 16"><path d="M5.5 4L2.5 7l3 3M3 7h6.5a4 4 0 0 1 0 8H8" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round"/></symbol>
      <symbol id="link" viewBox="0 0 20 20"><path d="M8.6 11.4a3.2 3.2 0 0 0 4.5 0l2.3-2.3a3.2 3.2 0 0 0-4.5-4.5l-.9.9M11.4 8.6a3.2 3.2 0 0 0-4.5 0l-2.3 2.3a3.2 3.2 0 0 0 4.5 4.5l.9-.9" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round"/></symbol>
      <symbol id="search" viewBox="0 0 20 20"><circle cx="8.6" cy="8.6" r="5" fill="none" stroke="currentColor" strokeWidth="1.6"/><path d="m12.3 12.3 4.4 4.4" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round"/></symbol>
      <symbol id="pin" viewBox="0 0 20 20"><circle cx="10" cy="10" r="7" fill="none" stroke="currentColor" strokeWidth="1.6"/><path d="m6.8 10.2 2.2 2.2 4.2-4.4" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round"/></symbol>
    </svg>
  );
}

export function Ico({ id, className, style }: { id: string; className?: string; style?: React.CSSProperties }) {
  return (
    <svg aria-hidden="true" className={className} style={style}>
      <use href={`#${id}`} />
    </svg>
  );
}
