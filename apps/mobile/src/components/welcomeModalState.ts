/**
 * Whether WelcomeTourModal is on screen. It is an RN Modal: presenting it
 * while a navigator modal (check-in wizard, launch prompt) presents leaves an
 * invisible layer that eats every touch, so the other openers yield to it.
 */
let welcomeModalVisible = false;

export function setWelcomeModalVisible(visible: boolean): void {
  welcomeModalVisible = visible;
}

export function isWelcomeModalActive(): boolean {
  return welcomeModalVisible;
}
