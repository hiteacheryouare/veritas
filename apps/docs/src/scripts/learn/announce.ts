export function announcer(region: HTMLElement, delay = 700) {
  let timer: ReturnType<typeof setTimeout> | undefined;
  let last = "";
  return (message: string) => {
    clearTimeout(timer);
    timer = setTimeout(() => {
      if (message === last) return;
      last = message;
      region.textContent = message;
    }, delay);
  };
}
