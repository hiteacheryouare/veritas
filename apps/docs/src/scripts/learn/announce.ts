export function announcer(region: HTMLElement, delay = 700) {
  let timer: ReturnType<typeof setTimeout> | undefined;
  return (message: string) => {
    clearTimeout(timer);
    timer = setTimeout(() => {
      region.textContent = message;
    }, delay);
  };
}
