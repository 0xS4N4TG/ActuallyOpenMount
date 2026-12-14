import type { ReactNode } from "react";

// The little macOS window the reference uses for every mock-up.
export function Win({
  title,
  right,
  children,
  style,
  bare,
}: {
  title?: ReactNode;
  right?: ReactNode;
  children: ReactNode;
  style?: React.CSSProperties;
  bare?: ReactNode; // replaces the title text in the bar
}) {
  return (
    <div className="mwin" style={style}>
      <div className="mbar">
        {bare ?? (
          <>
            <i />
            <i />
            <i />
            <em>{title}</em>
            {right ? <span className="r">{right}</span> : null}
          </>
        )}
      </div>
      {children}
    </div>
  );
}
