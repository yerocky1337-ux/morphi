import Foundation
import CoreText
import AVFoundation
import ImageIO

/// All times here are seconds on the original recording, including the offset
/// chosen in the player. A clip trims this timeline without retiming the words.
struct MusicMovie: Sendable {
    struct Segment: Equatable, Sendable {
        let start: Double
        let end: Double
        var length: Double { end - start }

        init(from: Double, to: Double, duration: Double) {
            let minimum = min(1, duration)
            start = min(max(0, from), duration - minimum)
            end = max(start + minimum, min(to, duration))
        }
        func moved(to position: Double, duration: Double) -> Self {
            let x = max(0, min(position, duration-length))
            return Self(from: x, to: x + length, duration: duration)
        }
    }

    struct Card: Equatable, Sendable {
        let time: Double
        let words: String
        let visible: Int
        var display: String { String(words.prefix(visible)) }
    }
    let title: String
    let artist: String
    let duration: Double
    let audio: URL?
    let cards: [Card]
    let chorus: Segment?
    let precise: Bool

    init?(_ lyrics: TimedLyrics, offset: Double, title: String, artist: String, duration: Double, audio: URL?) {
        guard lyrics.hasTimedLines, duration.isFinite, (1...7200).contains(duration),
              offset.isFinite, abs(offset) <= 120, lyrics.lines.count <= 12_000 else { return nil }
        self.title = String(title.prefix(160))
        self.artist = String(artist.prefix(160))
        self.duration = duration
        self.audio = audio?.isFileURL == true ? audio : nil
        var entries = [Card]()
        var candidates = [(String, Double)]()
        var timed = true
        var bytes = 0
        func put(_ at: Double, _ page: String = "", _ count: Int = 0) {
            guard at.isFinite, at < duration else { return }
            let t = max(0,at)
            if let last = entries.last {
                if last.time > t { return }
                if last.time == t { entries.removeLast() }
                else if last.words == page && last.visible == count { return }
            }
            entries.append(Card(time: t, words: page, visible: count))
        }
        put(0)
        for (i,line) in lyrics.lines.enumerated() {
            let start = line.time-offset
            let end = min(duration, lyrics.lineEnd(i, fallbackDuration: duration)-offset)
            guard start < duration, end > 0 else { continue }
            bytes += line.text.utf8.count
            guard bytes <= 1_048_576, line.text.utf8.count <= 16384, entries.count <= 32_000 else { return nil }
            let phrases = line.text.split(whereSeparator: \.isWhitespace)
            guard !phrases.isEmpty else { put(start); continue }
            let clean = phrases.joined(separator: " ").lowercased()
            candidates.append((clean,start))
            let exact = !(line.cues ?? []).isEmpty
            if !exact { timed = false }
            let span = min(end-start, max(1.05, Double(line.text.utf16.count)*0.16))
            let length = Double(max(1, line.text.utf16.count))
            // A word with its own enhanced LRC cue starts at that cue. In ordinary
            // LRC, distribute starts by their actual offsets, respecting line ends.
            var cueIndex = 0, page = "", stops = [(time: Double, count: Int)]()
            func flush() {
                for part in stops { put(part.time, page, part.count) }
                page = ""
                stops.removeAll(keepingCapacity: true)
            }
            var lastWord = start
            for phrase in phrases {
                let x = phrase.startIndex.utf16Offset(in: line.text)
                var time = start + span * Double(x)/length
                if let cues = line.cues, !cues.isEmpty {
                    while cueIndex+1 < cues.count, cues[cueIndex+1].offset <= x { cueIndex += 1 }
                    let anchor = cues[cueIndex]
                    let next = cueIndex+1 < cues.count ? cues[cueIndex+1] :
                        TimedLyrics.Line.Cue(at: end+offset, offset: Int(length))
                    let fraction = Double(max(0,x-anchor.offset))/Double(max(1,next.offset-anchor.offset))
                    time = anchor.at-offset + (min(end+offset,next.at)-anchor.at)*fraction
                }
                guard time < end else { break }
                if page.isEmpty && stops.isEmpty && time > start+0.12 { put(start) }
                var remainder = phrase
                while !remainder.isEmpty {
                    let chunk = remainder.prefix(32)
                    if page.count+chunk.count+1 > 32 || stops.count == 6 { flush() }
                    if !page.isEmpty { page += " " }
                    page += chunk
                    remainder = remainder.dropFirst(chunk.count)
                    stops.append((max(lastWord,time), page.count))
                    if !remainder.isEmpty { flush(); time += max(0, end-time)/Double(1+(remainder.count+31)/32) }
                }
                lastWord = time
            }
            flush()
            if let lastCue = line.cues?.last, lastCue.offset == line.text.utf16.count,
               lastCue.at-offset < end-0.18 { put(lastCue.at-offset) }
            else if end-lastWord > 3.5 { put(lastWord+2.25) }
        }
        guard entries.contains(where: { !$0.words.isEmpty }) else { return nil }
        cards = entries
        precise = timed
        // A repeated pair of consecutive lines is a hint, not a guaranteed chorus.
        var seen = [String:Int]()
        var suggestion: Segment?
        for i in candidates.indices.dropLast() {
            let key = candidates[i].0 + "\n" + candidates[i+1].0
            if let first = seen[key], candidates[i].1 - candidates[first].1 >= 8, i-first >= 2 {
                var j = 2
                while i+j < candidates.count, first+j < i, candidates[i+j].0 == candidates[first+j].0,
                      candidates[first+j].1-candidates[first].1 < 60 { j += 1 }
                let a = candidates[first].1
                let b = candidates[first+j].1
                let segment = Segment(from: a, to: min(a+60,b), duration: duration)
                if segment.length > (suggestion?.length ?? 0) { suggestion = segment }
            } else if seen[key] == nil { seen[key] = i }
        }
        chorus = suggestion
    }

    func index(at time: Double) -> Int {
        var a = 0, b = cards.count
        while a+1 < b {
            let mid = (a+b)/2
            if cards[mid].time <= time { a = mid } else { b = mid }
        }
        return a
    }
    func preset(_ seconds: Double, at time: Double) -> Segment {
        let start = max(0, min(time,duration-seconds))
        return Segment(from: start,to: start+seconds,duration: duration)
    }
    func hasWords(in segment: Segment) -> Bool {
        for i in index(at: segment.start)..<cards.count {
            if cards[i].time >= segment.end { break }
            if cards[i].visible > 0 { return true }
        }
        return false
    }
}

/// Draw from the whole line's layout, even before its last word is visible.
/// This keeps already visible words at the same baseline as the text grows.
enum MusicMoviePage {
    static let width = 720, height = 1280

    static func paint(_ movie: MusicMovie, card: MusicMovie.Card, in context: CGContext) {
        let black = CGColor(gray: 0.06, alpha: 1)
        let pink = CGColor(red: 1,green: 0.17,blue: 0.36,alpha: 1)
        context.setFillColor(CGColor(red: 0.967,green: 0.966,blue: 0.975,alpha: 1))
        context.fill(CGRect(x:0,y:0,width:width,height:height))
        context.textMatrix = .identity
        func text(_ s: String, font: String, size: CGFloat, color: CGColor) -> NSAttributedString {
            let face = CTFontCreateWithName(font as CFString,size,nil)
            return NSAttributedString(string:s,attributes:[
                NSAttributedString.Key(kCTFontAttributeName as String):face,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):color])
        }
        func label(_ name: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat,
                   _ face: String, _ maxWidth: Double, _ color: CGColor) {
            let line = CTLineCreateWithAttributedString(text(name, font: face,size:size,color:color))
            let dots = CTLineCreateWithAttributedString(text("…",font:face,size:size,color:color))
            context.textPosition = CGPoint(x:x,y:y)
            CTLineDraw(CTLineCreateTruncatedLine(line,maxWidth,.end,dots) ?? line,context)
        }
        label("nora",80,1096,60,"HelveticaNeue-Bold",143,black)
        context.setFillColor(pink)
        context.fillEllipse(in: CGRect(x:216,y:1096,width:14,height:14))
        label(movie.title,254,1123,24,"HelveticaNeue-Bold",388,black)
        label(movie.artist,254,1092,23,"HelveticaNeue-Medium",388,pink)
        guard !card.words.isEmpty else { return }
        let count = card.words.utf16.count
        let reveal = card.display.utf16.count
        let s = card.words as NSString
        let maxWidth = 560.0
        for size in stride(from: 158.0,through: 34.0,by: -4.0) {
            let lineHeight = size*1.1
            let string = text(card.words, font: "HelveticaNeue",size:size,color:black)
            let setter = CTTypesetterCreateWithAttributedString(string)
            var cursor = 0, ranges = [NSRange]()
            var fits = true
            while cursor < count {
                let length = CTTypesetterSuggestLineBreak(setter,cursor,maxWidth)
                if length <= 0 { fits = false; break }
                let last = cursor+length
                if last < count, s.character(at:last-1) != 32, s.character(at:last) != 32, size > 35 {
                    fits = false; break
                }
                ranges.append(NSRange(location: cursor,length:length))
                cursor = last
                if CGFloat(ranges.count)*lineHeight > 700 { fits = false; break }
            }
            if !fits { continue }
            var y = 665+CGFloat(ranges.count-1)*lineHeight*0.5-size*0.32
            for range in ranges where range.location < reveal {
                let visible = NSRange(location:range.location,length:min(reveal-range.location,range.length))
                let line = CTLineCreateWithAttributedString(string.attributedSubstring(from: visible))
                context.textPosition = CGPoint(x:80,y:y)
                CTLineDraw(line,context)
                y -= lineHeight
            }
            return
        }
    }
}
