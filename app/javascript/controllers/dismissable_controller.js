import { Controller } from "@hotwired/stimulus"
import { computePosition, shift } from "https://cdn.jsdelivr.net/npm/@floating-ui/dom@1.6.10/+esm"

// Closes a <details> disclosure when the click lands outside it.
//
// The rail's popups are built two different ways: the location picker nests its
// popup inside the <details>, while the tags and organizers popups are separate
// elements revealed by a body:has(details[open]) CSS rule. Pass popupId for the
// second kind so clicks inside that popup don't count as "outside"; mark the
// first kind's popup as the "floating" target. Either way the popup is placed
// under its <details> each time it opens, left-aligned, and kept inside the
// viewport so it isn't cut off on a phone.
export default class extends Controller {
  static targets = ["floating"];
  static values = { popupId: String };

  connect() {
    this.onDocumentClick = this.onDocumentClick.bind(this);
    this.onKeydown = this.onKeydown.bind(this);
    this.onToggle = this.onToggle.bind(this);
    document.addEventListener("click", this.onDocumentClick);
    document.addEventListener("keydown", this.onKeydown);
    this.element.addEventListener("toggle", this.onToggle);
  }

  disconnect() {
    document.removeEventListener("click", this.onDocumentClick);
    document.removeEventListener("keydown", this.onKeydown);
    this.element.removeEventListener("toggle", this.onToggle);
  }

  onToggle() {
    const popup = this.popup ?? (this.hasFloatingTarget ? this.floatingTarget : null);
    if (!this.element.open || !popup) { return; }

    computePosition(this.element, popup, {
      placement: "bottom-start",
      middleware: [shift({ padding: 8 })]
    }).then(({ x, y }) => {
      popup.style.left = `${x}px`;
      popup.style.top = `${y}px`;
    });
  }

  onDocumentClick(event) {
    if (!this.element.open) { return; }
    if (this.element.contains(event.target)) { return; }
    if (this.popup?.contains(event.target)) { return; }

    this.close();
  }

  onKeydown(event) {
    if (event.key === "Escape" && this.element.open) { this.close(); }
  }

  close() {
    this.element.removeAttribute("open");
  }

  get popup() {
    return this.hasPopupIdValue ? document.getElementById(this.popupIdValue) : null;
  }
}
