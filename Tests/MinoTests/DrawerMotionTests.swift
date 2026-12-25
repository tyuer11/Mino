#if MINO_TEST
import Foundation

func testDrawerMotion() throws {
    for reduced in [false, true] {
        for rate in [30.0, 60, 90, 120, 144] {
            var state = DrawerMotion()
            state.begin(show: true, at: 0, reduced: reduced)
            let duration = state.duration
            var last = 0.0
            for step in 0...Int(ceil(duration * rate)) {
                state.advance(to: Double(step) / rate)
                precondition(state.progress >= last && state.progress <= 1)
                last = state.progress
            }
            precondition(state.progress == 1 && state.velocity == 0)
            state.begin(show: false, at: 1, reduced: reduced)
            let exit = state.duration
            for step in 0...Int(ceil(exit * rate)) {
                let now = 1 + Double(step) / rate
                state.advance(to: now)
                precondition(state.progress >= 0 && state.progress <= last)
                last = state.progress
                var reversed = state
                reversed.begin(show: true, at: now, reduced: reduced)
                reversed.advance(to: now)
                precondition(abs(reversed.progress - last) < 1e-8)
                var prior = reversed.progress
                for i in 1...Int(rate * 0.4) {
                    reversed.advance(to: now + Double(i) / rate)
                    precondition((0...1).contains(reversed.progress))
                    // Bound per-frame progress by the peak normalized easing slope.
                    let speedLimit = 2.2 / duration
                    precondition(abs(reversed.progress - prior) <= speedLimit / rate)
                    prior = reversed.progress
                }
                precondition(reversed.progress == 1 && reversed.velocity == 0)
            }
            precondition(state.progress == 0 && state.velocity == 0)
        }
    }
    print("PASS reversible sidebar motion from 30 to 144 Hz and reduced motion")
}
#endif
