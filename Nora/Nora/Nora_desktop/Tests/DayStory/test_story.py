import pathlib
import subprocess
import tempfile
import unittest


class DayStoryTests(unittest.TestCase):
    def test_summary_content(self):
        desktop = pathlib.Path(__file__).resolve().parents[2]
        source = (desktop / "Sources/DayStory.swift").read_text()
        start = source.index("    struct Story {")
        end = source.index("    /// История за день по журналам Норы.")
        model = "import Foundation\nstruct CommandEntry { let date: Date; let text: String }\nenum DayStory {\n" + source[start:end] + "\n}\n"
        checks = '''import Foundation
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 3 * 3600)!
let day = Date(timeIntervalSince1970: 1_700_000_000)
let noise = [CommandEntry(date: day, text: "По расписанию: история дня"),
             CommandEntry(date: day.addingTimeInterval(1200), text: "Громкость 20")]
let empty = DayStory.make(day: day, artists: [:], songs: [:], commands: noise, talks: 0, calendar: calendar)
precondition(empty.isEmpty)
precondition(empty.plain.contains("ничего не записала"))
let entries = noise + [CommandEntry(date: day.addingTimeInterval(30), text: "Открыла заметки")]
let story = DayStory.make(day: day, artists: ["Музыкант": 120], songs: [:], commands: entries, talks: 1, calendar: calendar)
precondition(story.plain.contains("Открыла заметки"))
precondition(story.plain.lowercased().contains("разговоров с норой: 1"))
precondition(!story.plain.contains("По расписанию"))
precondition(!story.plain.contains("Первое дело"))
print("DayStory checks passed")
'''
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp)
            (path / "Model.swift").write_text(model)
            (path / "main.swift").write_text(checks)
            subprocess.run(["xcrun", "swiftc", str(path / "Model.swift"), str(path / "main.swift"), "-o", str(path / "test")], check=True)
            subprocess.run([str(path / "test")], check=True)


if __name__ == "__main__":
    unittest.main()
