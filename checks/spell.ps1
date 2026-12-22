# Used by checks/words.py: reads words (one per line) and writes back those Windows' own spelling checker knows, in
# American or (where it's installed) British English. Nothing leaves this computer.
param([string]$In, [string]$Out)
Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

[ComImport, Guid("B7C82D61-FBE8-4B47-9B27-6C0D2E0DE0A3"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface ISpellingError { uint StartIndex { get; } uint Length { get; } int CorrectiveAction { get; } string Replacement { [return: MarshalAs(UnmanagedType.LPWStr)] get; } }
[ComImport, Guid("803E3BD4-2828-4410-8290-418D1D73C762"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IEnumSpellingError { [PreserveSig] int Next([MarshalAs(UnmanagedType.Interface)] out ISpellingError value); }
[ComImport, Guid("B6FD0B71-E2BC-4653-8D05-F197E412770B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface ISpellChecker {
  string LanguageTag { [return: MarshalAs(UnmanagedType.LPWStr)] get; }
  IEnumSpellingError Check([MarshalAs(UnmanagedType.LPWStr)] string text);
}
[ComImport, Guid("8E018A9D-2415-4677-BF08-794EA61F94BB"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface ISpellCheckerFactory {
  System.Runtime.InteropServices.ComTypes.IEnumString SupportedLanguages { get; }
  int IsSupported([MarshalAs(UnmanagedType.LPWStr)] string languageTag);
  ISpellChecker CreateSpellChecker([MarshalAs(UnmanagedType.LPWStr)] string languageTag);
}
[ComImport, Guid("7AB36653-1796-484B-BDFA-E74F1DB7C1DC")] public class SpellCheckerFactory {}

public static class Speller {
  public static string Run(string input, string output) {
    var f = (ISpellCheckerFactory)new SpellCheckerFactory();
    var with = new List<ISpellChecker>(); var names = "";
    foreach (var l in new[] { "en-US", "en-GB" }) if (f.IsSupported(l) != 0) { with.Add(f.CreateSpellChecker(l)); names += l + " "; }
    // Many words at a time (asking about each on its own is slow): where the mistakes start says which words are wrong.
    var words = File.ReadAllLines(input, Encoding.UTF8); var right = new bool[words.Length];
    foreach (var c in with) for (int from = 0; from < words.Length; from += 400) {
      var text = new StringBuilder(); var at = new Dictionary<uint, int>(); int to = Math.Min(from + 400, words.Length);
      for (int i = from; i < to; i++) { at[(uint)text.Length] = i; text.Append(words[i]).Append("\n"); }
      var wrong = new HashSet<int>(); var errors = c.Check(text.ToString()); ISpellingError e;
      while (errors.Next(out e) == 0) { int i; if (at.TryGetValue(e.StartIndex, out i)) wrong.Add(i); }
      for (int i = from; i < to; i++) if (!wrong.Contains(i)) right[i] = true;
    }
    var kept = new List<string>();
    for (int i = 0; i < words.Length; i++) if (right[i]) kept.Add(words[i]);
    File.WriteAllLines(output, kept, new UTF8Encoding(false));
    return names + kept.Count;
  }
}
"@
[Speller]::Run($In, $Out)
