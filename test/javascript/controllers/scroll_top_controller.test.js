import { buildControllerFixture } from "../support/controller_fixture"
import { afterEach, expect, it, vi } from "vitest"
import ScrollTopController from "controllers/scroll_top_controller"

afterEach(() => vi.restoreAllMocks())

it("scrolls the page back to the top", () => {
  const scrollTo = vi.spyOn(window, "scrollTo").mockImplementation(() => {})
  const controller = buildControllerFixture(ScrollTopController)

  controller.toTop()

  expect(scrollTo).toHaveBeenCalledWith({ top: 0, left: 0, behavior: "instant" })
})
