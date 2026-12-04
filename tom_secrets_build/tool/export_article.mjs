// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The articles as Medium takes them (doc/README.md, "The articles"): each
// document of [articleDocuments] in `<doc>/` becomes
// `<doc>/article/<name>.medium.md`, with its diagrams' PNGs beside it in
// `<doc>/article/images/<name>/`:
//
// - each diagram's SVG image becomes its PNG, as an absolute address (Medium
//   fetches images by URL), and its Mermaid comment is left out;
// - every relative link becomes an absolute GitHub address in the
//   tom_secrets_manager repository; a link to a heading of the document
//   itself points at the document on GitHub (Medium has no anchors);
// - the italic paragraph under the title (the abstract) stays there, as the
//   article's subtitle;
// - each paragraph and list item is joined onto one line, as Medium's editor
//   takes pasted text.
//
//   node tool/export_article.mjs <doc folder>           write
//   node tool/export_article.mjs --check <doc folder>   fail when stale
//
// The diagrams must be exported first (tool/render_diagrams.mjs): a missing
// or stale PNG is refused.

import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join, posix, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

import { exportedHash, exportPaths, parseDocument, sourceHash } from './docs_lib.mjs';

/** The repository's address on GitHub, for links. */
export const repositoryBlob = 'https://github.com/al-the-bear/tom_secrets_manager/blob/main';

/** Where GitHub serves the repository's files raw, for images. */
export const repositoryRaw = 'https://raw.githubusercontent.com/al-the-bear/tom_secrets_manager/main';

/** The documents of `doc/` that are articles, in the order they are read. */
export const articleDocuments = ['overview.md', 'password_manager.md', 'server_secrets.md'];

/** The folder of the articles, relative to the doc folder. */
export const articleFolder = 'article';

/** The article of [document] (`overview.md`), relative to the doc folder. */
export function articleFile(document) {
  return `${articleFolder}/${stem(document)}.medium.md`;
}

/** The folder of [document]'s article images, relative to the doc folder. */
export function articleImages(document) {
  return `${articleFolder}/images/${stem(document)}`;
}

function stem(document) {
  return document.replace(/\.md$/, '');
}

function marker(document) {
  return (
    `<!-- Generated from doc/${document} by tom_secrets_build/tool/export_article.mjs: ` +
    'edit the document and export again. -->'
  );
}

/** The absolute address of [target], a link of [document] in `doc/` of the
 *  repository: a relative path resolved from `doc/`, an anchor pointing at
 *  [document]. Other targets are returned as they are. */
export function absoluteTarget(target, document) {
  if (/^[a-z][a-z0-9+.-]*:/i.test(target)) return target;
  if (target.startsWith('#')) return `${repositoryBlob}/doc/${document}${target}`;
  const [path, anchor] = target.split('#');
  const inRepository = posix.normalize(posix.join('doc', path));
  if (inRepository.startsWith('..')) {
    throw new Error(`the link ${target} leaves the repository`);
  }
  return `${repositoryBlob}/${inRepository}${anchor === undefined ? '' : `#${anchor}`}`;
}

/** [lines] with every paragraph and list item joined onto one line; code,
 *  tables, headings and blank lines kept. */
export function unwrap(lines) {
  const out = [];
  let inCode = false;
  const opensBlock = (l) => /^(#|\||```|~~~|>|!\[|<)/.test(l.trim());
  const isItem = (l) => /^\s*([-*]|\d+\.)\s/.test(l);
  for (const line of lines) {
    if (/^\s*(```|~~~)/.test(line)) {
      inCode = !inCode;
      out.push(line);
      continue;
    }
    if (inCode || line.trim() === '' || opensBlock(line) || isItem(line)) {
      out.push(line);
      continue;
    }
    const previous = out.length ? out[out.length - 1] : '';
    const joinable =
      previous.trim() !== '' &&
      !/^(#|\||```|~~~|!\[|<)/.test(previous.trim()) &&
      !inCode;
    if (joinable) out[out.length - 1] = `${previous.trimEnd()} ${line.trim()}`;
    else out.push(line);
  }
  return out;
}

/** The article made of [text], the document [document] of `doc/`:
 *  `{markdown, images}`, the images the diagrams' ids whose PNGs it shows. */
export function articleFromDocument(text, document) {
  const parsed = parseDocument(text);
  const images = parsed.diagrams.map((d) => d.id);
  const byImage = new Map(parsed.diagrams.map((d) => [d.image, d.id]));
  // The diagrams' comments (and any other HTML comment) are left out.
  const withoutComments = text.replace(/<!--[\s\S]*?-->\n?/g, '');
  const linked = withoutComments.split('\n').map((line) =>
    line.replace(/(!?)\[([^\]]*)\]\(([^)\s]+)\)/g, (_, bang, label, target) => {
      const id = bang ? byImage.get(target) : undefined;
      const to = id
        ? `${repositoryRaw}/doc/${articleImages(document)}/${id}.png`
        : absoluteTarget(target, document);
      return `${bang}[${label}](${to})`;
    }),
  );
  const lines = unwrap(linked);
  // At most one blank line in a row, where a comment was taken out.
  const tidy = lines.filter((l, i) => !(l.trim() === '' && (lines[i - 1] ?? '').trim() === ''));
  return { markdown: `${marker(document)}\n\n${tidy.join('\n').trim()}\n`, images };
}

/** Writes (or with [check] compares) the article of [document] in [doc];
 *  answers the problems found. */
function exportOne(doc, document, check) {
  const source = join(doc, document);
  if (!existsSync(source)) return [`${source} is missing: every article's document is in doc/`];
  const text = readFileSync(source, 'utf8');
  const parsed = parseDocument(text);
  const problems = [];
  for (const d of parsed.diagrams) {
    const { svg, png } = exportPaths(source, d.id);
    if (!existsSync(svg) || !existsSync(png) || exportedHash(readFileSync(svg, 'utf8')) !== sourceHash(d.source)) {
      problems.push(`diagram ${d.id} of ${document} is not exported or stale: run tool/render_diagrams.mjs`);
    }
  }
  if (problems.length) return problems;
  const { markdown, images } = articleFromDocument(text, document);
  const file = join(doc, articleFile(document));
  const imageDir = join(doc, articleImages(document));
  if (check) {
    if (!existsSync(file) || readFileSync(file, 'utf8') !== markdown) {
      problems.push(`${file} is not the current ${document}: run tool/export_article.mjs`);
    }
    for (const id of images) {
      const copy = join(imageDir, `${id}.png`);
      const { png } = exportPaths(source, id);
      if (!existsSync(copy) || !readFileSync(copy).equals(readFileSync(png))) {
        problems.push(`${copy} is not the current PNG: run tool/export_article.mjs`);
      }
    }
    const stray = existsSync(imageDir)
      ? readdirSync(imageDir).filter((n) => !images.includes(n.replace(/\.png$/, '')))
      : [];
    for (const name of stray) problems.push(`${join(imageDir, name)} is no diagram of ${document}`);
    return problems;
  }
  rmSync(imageDir, { recursive: true, force: true });
  mkdirSync(imageDir, { recursive: true });
  for (const id of images) copyFileSync(exportPaths(source, id).png, join(imageDir, `${id}.png`));
  writeFileSync(file, markdown);
  return problems;
}

/** The files and folders the articles of [articleDocuments] own in
 *  `article/` and `article/images/`. */
function ownedNames() {
  const stems = articleDocuments.map(stem);
  return {
    files: new Set([...stems.map((s) => `${s}.medium.md`), 'images']),
    images: new Set(stems),
  };
}

/** Writes (or with [check] compares) every article in [doc]; answers the
 *  problems found. With [check], anything else in `article/` is a problem;
 *  without it, it is removed. */
export function exportArticles(doc, { check = false } = {}) {
  const problems = articleDocuments.flatMap((d) => exportOne(doc, d, check));
  const owned = ownedNames();
  const folder = join(doc, articleFolder);
  const strays = [
    ...(existsSync(folder) ? readdirSync(folder).filter((n) => !owned.files.has(n)).map((n) => join(folder, n)) : []),
    ...(existsSync(join(folder, 'images'))
      ? readdirSync(join(folder, 'images'))
          .filter((n) => !owned.images.has(n))
          .map((n) => join(folder, 'images', n))
      : []),
  ];
  for (const path of strays) {
    if (check) problems.push(`${path} belongs to no article`);
    else rmSync(path, { recursive: true, force: true });
  }
  return problems;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2);
  const check = args.includes('--check');
  const docs = args.filter((a) => a !== '--check');
  if (docs.length !== 1) {
    process.stderr.write('usage: node tool/export_article.mjs [--check] <doc folder>\n');
    process.exit(2);
  }
  const doc = resolve(docs[0]);
  const problems = exportArticles(doc, { check });
  for (const p of problems) process.stdout.write(`${p}\n`);
  if (problems.length) process.exit(1);
  process.stdout.write(
    check
      ? 'the articles are current\n'
      : articleDocuments.map((d) => `wrote ${join(doc, articleFile(d))}\n`).join(''),
  );
}
