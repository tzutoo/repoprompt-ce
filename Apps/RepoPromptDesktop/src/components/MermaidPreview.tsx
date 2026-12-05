import { useEffect, useState } from 'react';
import mermaid from 'mermaid';

let mermaidInitialized = false;

export function extractMermaidBlocks(source: string): string[] {
  const blocks: string[] = [];
  const regex = /```mermaid\s*\n([\s\S]*?)```/gi;
  let match: RegExpExecArray | null = regex.exec(source);
  while (match !== null) {
    const trimmed = match[1].trim();
    if (trimmed) blocks.push(trimmed);
    match = regex.exec(source);
  }
  return blocks;
}

interface MermaidPreviewProps {
  source: string;
  isRawMermaid: boolean;
}

export function MermaidPreview({ source, isRawMermaid }: MermaidPreviewProps) {
  const [svgs, setSvgs] = useState<string[]>([]);
  const [renderError, setRenderError] = useState<string | null>(null);

  useEffect(() => {
    if (!mermaidInitialized) {
      mermaid.initialize({ startOnLoad: false, theme: 'dark', securityLevel: 'strict' });
      mermaidInitialized = true;
    }

    const diagrams = isRawMermaid ? [source.trim()].filter(Boolean) : extractMermaidBlocks(source);
    if (diagrams.length === 0) {
      setSvgs([]);
      setRenderError(null);
      return;
    }

    let cancelled = false;
    (async () => {
      try {
        const rendered: string[] = [];
        for (let i = 0; i < diagrams.length; i += 1) {
          const { svg } = await mermaid.render(`rpce-mermaid-${Date.now()}-${i}`, diagrams[i]);
          rendered.push(svg);
        }
        if (!cancelled) {
          setSvgs(rendered);
          setRenderError(null);
        }
      } catch (err) {
        if (!cancelled) {
          setRenderError(err instanceof Error ? err.message : String(err));
        }
      }
    })();

    return () => {
      cancelled = true;
    };
  }, [source, isRawMermaid]);

  if (renderError) {
    return <div className="mermaid-error">Mermaid render error: {renderError}</div>;
  }
  if (svgs.length === 0) {
    return <div className="empty-state">No Mermaid diagrams found in this file.</div>;
  }

  return (
    <div className="mermaid-preview">
      {svgs.map((svg, idx) => (
        <div
          key={idx}
          className="mermaid-card"
          dangerouslySetInnerHTML={{ __html: svg }}
        />
      ))}
    </div>
  );
}
