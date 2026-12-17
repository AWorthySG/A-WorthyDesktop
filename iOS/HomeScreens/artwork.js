// The icon kit is optional. Only request the private files in local artwork mode.
const artwork = (() => {
  const options = new URLSearchParams(location.search);
  const colours = ['#d8f4e5', '#d3e8ff', '#fee3d4', '#e9dcfc', '#ffe7ad'];
  const letters = {
    whatsapp: 'WA', telegram: 'TG', safari: 'Sa', mail: 'M', photos: 'Ph',
    camera: 'Ca', phone: 'Tel', messages: 'Msg', chatgpt: 'GPT', github: 'GH',
    calendar: 'Cal', calculator: '±', contacts: 'ID', shitbox: 'Out', class: 'CF'
  };

  function setIcon(image, key, label) {
    const short = letters[key] || label.slice(0, 2);
    const colour = colours[(key.length + key.charCodeAt(0)) % colours.length];
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
      <rect width="100" height="100" rx="23" fill="${colour}"/>
      <text x="50" y="62" fill="#1e314c" font-family="system-ui" font-size="34" font-weight="700" text-anchor="middle">${short}</text>
    </svg>`;
    const fallback = 'data:image/svg+xml,' + encodeURIComponent(svg);
    image.onerror = () => {
      image.onerror = null;
      image.src = fallback;
    };
    image.src = options.has('art') ? 'Icons/' + key + '.png' : fallback;
  }

  for (const image of document.querySelectorAll('img[data-icon]')) {
    setIcon(image, image.dataset.icon, image.getAttribute('aria-label') || '');
  }
  for (const image of document.querySelectorAll('img[data-logo]')) {
    if (options.has('logo')) {
      image.onload = () => {
        image.hidden = false;
        if (image.nextElementSibling?.classList.contains('wordmark')) image.nextElementSibling.hidden = true;
      };
      image.src = 'Icons/' + image.dataset.logo + '.png';
    }
  }
  return { setIcon };
})();
