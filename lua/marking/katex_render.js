#!/usr/bin/env node
'use strict';

// Formula renderer for marking.nvim. Runs inside an isolated npm runtime:
//   node katex_render.js <runtimeDir> <input.json> <output.png>
// Official katex validates/parses the TeX; @vectojs/tex emits a self-contained
// SVG (KaTeX layout kernel); @resvg/resvg-js rasterizes it to a transparent PNG.
// Prints one JSON object: { ok: true, width, height, ... } or { ok: false, error }.

const fs = require('fs');
const path = require('path');

function emit(obj) {
  process.stdout.write(JSON.stringify(obj));
}

function fail(message) {
  emit({ ok: false, error: String(message || 'unknown error') });
  process.exit(0);
}

process.on('uncaughtException', (err) => {
  fail(err && err.stack ? err.stack : err);
});

try {
  const runtimeDir = process.argv[2];
  const inputPath = process.argv[3];
  const outputPath = process.argv[4];
  if (!runtimeDir || !inputPath || !outputPath) {
    fail('usage: katex_render.js <runtimeDir> <input.json> <output.png>');
  }

  const load = (name) => require(path.join(runtimeDir, 'node_modules', name));
  const katex = load('katex');
  const tex = load('@vectojs/tex');
  const { Resvg } = load('@resvg/resvg-js');

  const input = JSON.parse(fs.readFileSync(inputPath, 'utf8'));
  const latex = String(input.latex == null ? '' : input.latex);
  const displayMode = !!input.displayMode;
  const emPx = Number(input.emPx) > 0 ? Number(input.emPx) : 24;
  const color = typeof input.color === 'string' && input.color ? input.color : '#d4d4d4';
  const maxSize = Number(input.maxSize) > 0 ? Number(input.maxSize) : 20;
  const maxExpand = Number(input.maxExpand) > 0 ? Number(input.maxExpand) : 1000;

  if (!latex.trim()) {
    fail('empty formula');
  }

  // Validate with upstream KaTeX first so syntax errors use its messages.
  katex.renderToString(latex, {
    displayMode,
    throwOnError: true,
    strict: 'ignore',
    output: 'mathml',
    trust: false,
    maxSize,
    maxExpand,
  });

  const tree = tex.layout(latex, { displayMode, maxSize, maxExpand });
  const svgOut = tex.emitSVG(tree, { emPx, color });
  const widthEm = Number(svgOut.width);
  const heightEm = Number(svgOut.height) + Number(svgOut.depth || 0);
  const estW = Math.ceil(widthEm * emPx);
  const estH = Math.ceil(heightEm * emPx);
  if (!(estW > 0) || !(estH > 0)) {
    fail('empty formula');
  }
  if (estW > 12000 || estH > 12000 || estW * estH > 40000000) {
    fail('formula is too large to rasterize');
  }

  const resvg = new Resvg(svgOut.svg, {
    fitTo: { mode: 'original' },
    background: 'rgba(0,0,0,0)',
    font: { loadSystemFonts: false },
  });
  const rendered = resvg.render();
  fs.writeFileSync(outputPath, rendered.asPng());
  emit({
    ok: true,
    width: rendered.width,
    height: rendered.height,
    wEm: widthEm,
    hEm: heightEm,
  });
} catch (err) {
  fail(err && err.message ? err.message : err);
}
