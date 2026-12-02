// Drop-in C# (.NET / WinUI 3 / WPF / WinForms) trace recorder for `everystate conform`.
// Call sites are stripped completely in Release builds via `[Conditional("DEBUG")]`.
//
// Safety guarantees:
//   - Thread-safe lock so UI DispatcherQueue and background Task threads log in one ordered stream.
//   - Asserts no `null`, `float`, `double`, or `decimal` values are passed for TLA+ variables.

using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text.Json;

namespace EveryStateTesting;

public sealed class ConformObserver : IDisposable
{
    public static ConformObserver Shared { get; } = new();

    private readonly object _gate = new();
    private StreamWriter? _writer;

    private ConformObserver()
    {
        var path = Environment.GetEnvironmentVariable("CONFORM_TRACE_PATH");
        if (!string.IsNullOrWhiteSpace(path))
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
            var fs = new FileStream(path, FileMode.Append, FileAccess.Write, FileShare.Read);
            _writer = new StreamWriter(fs) { AutoFlush = true };
        }
    }

    private static void ValidateTlaValue(object? val, string path)
    {
        if (val is null)
        {
            Debug.Fail($"ConformObserver: {path} is null; everystate conform rejects null — use sentinel string.");
            return;
        }
        if (val is float or double or decimal)
        {
            Debug.Fail($"ConformObserver: {path} is floating-point; everystate conform requires integer.");
            return;
        }
        if (val is IDictionary dict)
        {
            foreach (DictionaryEntry entry in dict)
            {
                var key = entry.Key?.ToString() ?? "";
                if (key == "...") continue;
                ValidateTlaValue(entry.Value, $"{path}.{key}");
            }
            return;
        }
        if (val is IEnumerable seq and not string)
        {
            int idx = 0;
            foreach (var item in seq)
            {
                ValidateTlaValue(item, $"{path}[{idx++}]");
            }
        }
    }

    /// <summary>Record one TLA+ observation line at a state commit point (action = null for Init).</summary>
    [Conditional("DEBUG")]
    public void Record(string? action, Dictionary<string, object> state, object? @params = null)
    {
        lock (_gate)
        {
            if (_writer is null) return;
            ValidateTlaValue(state, "state");

            var payload = new Dictionary<string, object>
            {
                ["ts"] = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                ["state"] = state
            };
            if (action is not null) payload["action"] = action;
            if (@params is not null) payload["params"] = @params;

            _writer.WriteLine(JsonSerializer.Serialize(payload));
        }
    }

    public void Dispose()
    {
        lock (_gate)
        {
            _writer?.Flush();
            _writer?.Dispose();
            _writer = null;
        }
    }
}
