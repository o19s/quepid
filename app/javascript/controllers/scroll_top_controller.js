import { Controller } from "@hotwired/stimulus"

// Scrolls the page back to the top. The judging page's turbo-frame swaps in the next
// query/doc pair without a full visit, so Turbo leaves the scroll where the rating
// buttons were; on a phone that's the bottom of the long previous document.
export default class extends Controller {
  toTop() {
    window.scrollTo({ top: 0, left: 0, behavior: "instant" })
  }
}
