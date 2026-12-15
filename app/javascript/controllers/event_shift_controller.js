import { Controller } from "@hotwired/stimulus"
import { post } from "@rails/request.js"

// Time slots ("shifts") on the event form. Each slot is an editable row; rows are
// submitted with the event as event_shifts_attributes.
export default class extends Controller {
  static targets = [ "list", "eventShiftName" ];

  // Adds a blank row. Its start defaults to the previous slot's end, or else the
  // event's start, so 8-11 / 11-3 / 3-5 style schedules take a few clicks.
  async addOption(event) {
    const count = this.element.querySelectorAll(".event-shift-item").length;
    const formData = new FormData();
    formData.append("event_shift_counter", count);
    formData.append("show_headcount", event.params.headcount === true || event.params.headcount === "true");

    const startsAt = this.defaultStartsAt();
    if (startsAt) { formData.append("event_shift[starts_at]", startsAt); }

    await post("/event_shifts", { body: formData, responseKind: "turbo-stream" });
  }

  renameEventShifts(event) {
    const newName = window.prompt("Enter new name", "Time slots");
    if (!newName) { return; }

    const labelElem = this.element.querySelector("#event_shift_switch .label-text");
    labelElem.textContent = newName;
    this.eventShiftNameTarget.value = newName;
  }

  removeOption(event) {
    const shiftElem = event.target.closest(".event-shift-item");
    shiftElem.classList.toggle("hidden", true);

    const destroyElem = shiftElem.querySelector(".event-shift-destroy");
    destroyElem.value = "1";
  }

  // "YYYY-MM-DDTHH:MM" for a datetime-local field, or null.
  defaultStartsAt() {
    const visibleRows = [...this.element.querySelectorAll(".event-shift-item:not(.hidden)")];
    const lastEnd = visibleRows.map((row) => row.querySelector(".event-shift-ends-at")?.value).filter(Boolean).pop();
    if (lastEnd) { return lastEnd; }

    const form = this.element.closest("form");
    const date = form?.querySelector("[name='event[starts_at_date]']")?.value;
    const time = form?.querySelector("[name='event[starts_at_time]']")?.value;
    if (date && time) { return `${date}T${time.slice(0, 5)}`; }
    if (date) { return `${date}T08:00`; }
    return null;
  }
}
