export async function applyWebSharePhoto(edit) {
  await edit('js/shareCard.js', [
    ['    const contentW = cardW - cardPad * 2;', `    const contentW = cardW - cardPad * 2;
    const photo = payload.showPhoto && coverAsset?.kind === 'idb' && coverUrl
      ? await loadImage(coverUrl).catch(() => null)
      : null;
    const scale = photo?.naturalWidth && photo?.naturalHeight
      ? Math.min(contentW / photo.naturalWidth, 980 / photo.naturalHeight)
      : 0;
    const photoW = scale ? photo.naturalWidth * scale : contentW;
    const photoH = scale ? photo.naturalHeight * scale : 300;`],
    ['      cursorH += 22 + 300; // 封面图', '      cursorH += 22 + photoH; // 封面图'],
    ['    const height = Math.max(420, cursorH);', '    const height = Math.max(420, Math.ceil(cursorH));'],
    [/      const photoH = 300;[\s\S]*?(?=      y \+= photoH;)/, `      if (scale) {
        const photoX = leftX + (contentW - photoW) / 2;
        try {
          ctx.drawImage(photo, photoX, y, photoW, photoH);
        } catch {
          drawCoverFallbackArtwork(ctx, leftX, y, contentW, photoH);
        }
      } else {
        drawCoverFallbackArtwork(ctx, leftX, y, contentW, photoH);
      }
`],
  ]);
}
