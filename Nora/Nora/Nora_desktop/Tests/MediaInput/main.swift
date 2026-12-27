import Foundation

for invalid in [-1, 0, 1, 2, 3, 5, 6, 7] { precondition(MediaInput.sampleCount(bytes: invalid) == nil) }
precondition(MediaInput.sampleCount(bytes: 24) == 6)
precondition(MediaInput.resampledCapacity(count: 48_000, from: 48_000, to: 16_000) == 17_024)
for invalid in [-1.0, 0.0, .nan, .infinity] {
    precondition(MediaInput.resampledCapacity(count: 3, from: invalid, to: 48_000) == nil)
    precondition(MediaInput.resampledCapacity(count: 3, from: 48_000, to: invalid) == nil)
}
precondition(MediaInput.resampledCapacity(count: 0, from: 48_000, to: 16_000) == nil)
precondition(MediaInput.resampledCapacity(count: .max, from: 1, to: 2) == nil)
for (w, h) in [(0, 0), (1, 1), (640, 1), (1, 480), (2, 2), (1920, 1080)] {
    let band = MediaInput.edgeBand(width: w, height: h)
    precondition((0...2).contains(band) && w >= band && h >= band)
}
print("PASS: sample strides, invalid rates, frame conversion, one-pixel edge bands")
