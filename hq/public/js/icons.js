// Windows XP icons (see public/assets).
export function icon(name, size = 32) {
  const img = document.createElement('img');
  img.className = 'ico';
  img.src = `/employee/assets/icons/${name}.png`;
  img.alt = '';
  img.width = size;
  img.height = size;
  img.draggable = false;
  return img;
}
