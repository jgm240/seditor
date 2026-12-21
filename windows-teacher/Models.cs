using System.Text.Json.Nodes;

namespace SEditorTeacher;

public class StudentInfo
{
    public string Id = "", Name = "", Snippet = "";
    public bool Online, Custom, Submitted, Watched, Participate, Away;
    public int Words, Min, Skipped, Answered, Total, AwayCount;

    public static StudentInfo From(JsonObject d) => new()
    {
        Id = (string?)d["id"] ?? "", Name = (string?)d["name"] ?? "", Snippet = (string?)d["snippet"] ?? "",
        Online = (bool?)d["online"] ?? false, Custom = (bool?)d["override"] ?? false, Submitted = (bool?)d["submitted"] ?? false,
        Watched = (bool?)d["watched"] ?? false, Participate = (bool?)d["participate"] ?? false, Away = (bool?)d["away"] ?? false,
        Words = (int?)d["words"] ?? 0, Min = (int?)d["min"] ?? 0, Skipped = (int?)d["skipped"] ?? 0, Answered = (int?)d["answered"] ?? 0,
        Total = (int?)d["total"] ?? 0, AwayCount = (int?)d["awayCount"] ?? 0,
    };
}

public class GradeRange { public string Label = ""; public double Min; }
public class Grading
{
    public string Kind = "1-5"; public bool HighBest = true; public double Max = 100, Deduction = 1; public string Lang = "en";
    public List<GradeRange> Grades = new();
}
public record Preset(string Id, string Name, List<string> Labels, List<double> Percents);
public record Lang(string Id, string Label);
public record Misspelled(string Word, int Count);
public class ResultRow
{
    public string Id = "", Name = "", Grade = "", ManualGrade = ""; public int Words, Errors, Min;
    public double AutoPoints, Points; public double? ManualPoints;
    public bool Manual, Participate, Submitted; public List<Misspelled> Misspelled = new();
}
public record LbEntry(int Rank, string Name, double Points, string Grade);
public record QuestionItem(string Id, string Text);
