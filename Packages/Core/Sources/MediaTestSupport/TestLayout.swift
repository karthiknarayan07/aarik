#if os(macOS)
    import AppKit

    /// Layout helpers for deterministic macOS view and SwiftUI hosting-view geometry assertions in tests.
    @MainActor
    public enum TestLayout {
        private static let requiredStablePasses = 3
        private static let runLoopSlice: TimeInterval = 0.005
        private static let visibilityAlphaThreshold: CGFloat = 0.001

        /// Runs layout passes and short main run-loop slices until every subview's frame and bounds
        /// stay unchanged for three consecutive passes, or until `timeout` elapses.
        public static func settle(_ view: NSView, animated: Bool = false, timeout: TimeInterval = 0.3) {
            let deadline = Date().addingTimeInterval(max(0, timeout))
            var previousSnapshot: [ViewGeometry]?
            var stablePasses = 0

            while true {
                performLayoutPass(on: view, animated: animated)
                let currentSnapshot = captureGeometry(of: view)

                if currentSnapshot == previousSnapshot {
                    stablePasses += 1
                    if stablePasses >= requiredStablePasses {
                        break
                    }
                } else {
                    previousSnapshot = currentSnapshot
                    stablePasses = 0
                }

                let now = Date()
                if now >= deadline {
                    break
                }

                let sliceEnd = min(deadline, now.addingTimeInterval(runLoopSlice))
                RunLoop.main.run(until: sliceEnd)
            }
        }

        /// Returns whether any visible child view in the hierarchy extends beyond its superview's
        /// bounds by more than `tolerance` points.
        public static func hasClippedSubviews(in view: NSView, tolerance: CGFloat = 1.0) -> Bool {
            guard isVisible(view) else { return false }
            return hasClippedDescendant(in: view, tolerance: max(0, tolerance))
        }

        private struct ViewGeometry: Equatable {
            let id: ObjectIdentifier
            let frame: CGRect
            let bounds: CGRect
            let isHidden: Bool
        }

        private static func performLayoutPass(on view: NSView, animated: Bool) {
            if !animated {
                NSAnimationContext.beginGrouping()
                NSAnimationContext.current.duration = 0
                NSAnimationContext.current.allowsImplicitAnimation = false
            }
            defer {
                if !animated {
                    NSAnimationContext.endGrouping()
                }
            }

            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            view.window?.layoutIfNeeded()
        }

        private static func captureGeometry(of root: NSView) -> [ViewGeometry] {
            var snapshots: [ViewGeometry] = []
            appendGeometry(of: root, to: &snapshots)
            return snapshots
        }

        private static func appendGeometry(of view: NSView, to snapshots: inout [ViewGeometry]) {
            snapshots.append(
                ViewGeometry(
                    id: ObjectIdentifier(view),
                    frame: view.frame,
                    bounds: view.bounds,
                    isHidden: view.isHidden
                )
            )
            for subview in view.subviews {
                appendGeometry(of: subview, to: &snapshots)
            }
        }

        private static func isVisible(_ view: NSView) -> Bool {
            !view.isHidden && view.alphaValue > visibilityAlphaThreshold
        }

        private static func hasClippedDescendant(in parent: NSView, tolerance: CGFloat) -> Bool {
            let parentBounds = parent.bounds.standardized
            let checkAgainstParent = !(parent is NSClipView) && !parentBounds.isNull && !parentBounds.isInfinite

            for child in parent.subviews {
                guard isVisible(child) else { continue }

                if checkAgainstParent {
                    let childFrame = child.frame.standardized
                    if !childFrame.isEmpty && !childFrame.isNull && !childFrame.isInfinite {
                        let horizontalOverflow = max(
                            parentBounds.minX - childFrame.minX,
                            childFrame.maxX - parentBounds.maxX
                        )
                        let verticalOverflow = max(
                            parentBounds.minY - childFrame.minY,
                            childFrame.maxY - parentBounds.maxY
                        )
                        if max(horizontalOverflow, verticalOverflow) > tolerance {
                            return true
                        }
                    }
                }

                if hasClippedDescendant(in: child, tolerance: tolerance) {
                    return true
                }
            }

            return false
        }
    }
#endif
