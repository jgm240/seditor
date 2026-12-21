using System.IO;
using System.Media;

namespace SEditorTeacher;

/// <summary>Synthesised drumroll sounds: 16-bit mono PCM built in memory and played through SoundPlayer (no audio files).</summary>
public sealed class DrumAudio
{
    const int Rate = 44100;
    static readonly Random Rng = new();

    static float[] Noise(int n, double decay, double tone)
    {
        var o = new float[n]; float last = 0;
        for (int i = 0; i < n; i++)
        {
            float r = (float)(Rng.NextDouble() * 2 - 1); float hp = r - last * (float)tone; last = r;
            o[i] = hp * (float)Math.Exp(-decay * i / Rate);
        }
        return o;
    }

    static void Play(float[] samples)
    {
        var ms = new MemoryStream(); var w = new BinaryWriter(ms);
        int bytes = samples.Length * 2;
        w.Write("RIFF"u8.ToArray()); w.Write(36 + bytes); w.Write("WAVEfmt "u8.ToArray()); w.Write(16); w.Write((short)1); w.Write((short)1);
        w.Write(Rate); w.Write(Rate * 2); w.Write((short)2); w.Write((short)16); w.Write("data"u8.ToArray()); w.Write(bytes);
        foreach (var f in samples) w.Write((short)(Math.Clamp(f, -1f, 1f) * 32000));
        ms.Position = 0;
        var sp = new SoundPlayer(ms); sp.Load(); sp.Play();      // Play() is asynchronous; separate instances overlap
    }

    public void Roll(double seconds)
    {
        int total = (int)(seconds * Rate) + 4000; var mix = new float[total]; double t = 0, step = 0.11;
        while (t < seconds)
        {
            var burst = Noise((int)(0.09 * Rate), 40, 0.55); float gain = (float)(0.18 + 0.55 * (t / seconds)); int start = (int)(t * Rate);
            for (int i = 0; i < burst.Length && start + i < total; i++) mix[start + i] += burst[i] * gain;
            t += step; step = Math.Max(0.028, step * 0.955);
        }
        Play(mix);
    }

    public void Boom(bool big)
    {
        int n = (int)((big ? 1.1 : 0.6) * Rate); var o = new float[n]; double phase = 0;
        for (int i = 0; i < n; i++)
        {
            double t = (double)i / Rate, f = Math.Max(45, (big ? 140 : 190) * Math.Exp(-6 * t)); phase += 2 * Math.PI * f / Rate;
            o[i] = (float)(Math.Sin(phase) * Math.Exp(-5 * t) * (big ? 0.9 : 0.6));
        }
        var crash = Noise(n, big ? 5 : 14, 0.3);
        for (int i = 0; i < n; i++) o[i] += crash[i] * (big ? 0.4f : 0.22f);
        Play(o);
    }

    public void Fanfare()
    {
        double[] notes = { 523, 659, 784, 1047 }; int n = (int)(1.6 * Rate); var o = new float[n];
        for (int k = 0; k < notes.Length; k++)
        {
            int start = (int)(k * 0.13 * Rate);
            for (int i = 0; i < n - start; i++) { double t = (double)i / Rate; o[start + i] += (float)(2 / Math.PI * Math.Asin(Math.Sin(2 * Math.PI * notes[k] * t)) * Math.Exp(-3.5 * t) * 0.3); }
        }
        Play(o);
    }
}
