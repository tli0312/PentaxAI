import Foundation

// Made by a script from Hugging Face's BERT code, so the Swift tokenizer and
// encoder are checked against the reference, not against themselves:
// - the token numbers come from transformers' BertTokenizerFast (lowercase,
//   accents stripped, Chinese characters split) with the small vocabulary below;
// - the tiny model (16 numbers wide, 2 layers, 2 heads, random weights) and
//   its first-token vectors come from transformers' FlaxBertModel.
// The real model is too large for the repository; RealSearchModelTests uses
// it when it's downloaded on the Mac running the tests.
enum TinyModel {
    /// One token per line, as vocab.txt. "##1" is listed twice: the later line wins.
    static let vocabulary = "[PAD]\u{a}[unused0]\u{a}[UNK]\u{a}[CLS]\u{a}[SEP]\u{a}[MASK]\u{a}the\u{a}a\u{a}camera\u{a}astro\u{a}##tracer\u{a}##s\u{a}how\u{a}do\u{a}i\u{a}turn\u{a}on\u{a}?\u{a}.\u{a},\u{a}!\u{a}-\u{a}(\u{a})\u{a}'\u{a}\"\u{a}un\u{a}##want\u{a}##ed\u{a}want\u{a}runn\u{a}##ing\u{a}run\u{a}k\u{a}1\u{a}##1\u{a}af\u{a}s\u{a}mark\u{a}ii\u{a}iso\u{a}100\u{a}##0\u{a}cafe\u{a}naive\u{a}resume\u{a}\u{76f4}\u{a}\u{4e2d}\u{a}\u{6587}\u{a}pixel\u{a}mapping\u{a}shutter\u{a}bulb\u{a}o\u{a}gps\u{a}##1\u{a}photograph\u{a}stars\u{a}without\u{a}trails\u{a}represent\u{a}this\u{a}sentence\u{a}for\u{a}searching\u{a}relevant\u{a}passages\u{a}:\u{a}\u{d7}\u{a}\u{b0}\u{a}%\u{a}/\u{a}f\u{a}2\u{a}##8\u{a}e\u{a}##v\u{a}ev\u{a}+\u{a}=\u{a}&\u{a}$\u{a}@\u{a}#\u{a}##a\u{a}##b\u{a}ab\u{a}x\u{a}##x\u{a}\u{fc}ber\u{a}uber\u{a}\u{3c9}\u{a}\u{3c3}\u{a}##\u{3c3}\u{a}is\u{a}it\u{a}my\u{a}white\u{a}balance\u{a}wb\u{a}menu\u{a}\u{25b6}\u{a}settings\u{a}"

    static let config = "{\"hidden_act\": \"gelu\", \"hidden_size\": 16, \"intermediate_size\": 32, \"layer_norm_eps\": 1e-12, \"max_position_embeddings\": 64, \"model_type\": \"bert\", \"num_attention_heads\": 2, \"num_hidden_layers\": 2, \"vocab_size\": 103}"

    /// Token numbers for awkward text: accents, punctuation, Chinese
    /// characters, control characters, unknown and overlong words, and a text
    /// cut at 512 tokens.
    static let tokenizerCases: [(text: String, ids: [Int32])] = [
        ("How do I turn on Astrotracer?", [3, 12, 13, 14, 15, 16, 9, 10, 17, 4]),
        ("unwanted running", [3, 26, 27, 28, 30, 31, 4]),
        ("K-1 Mark II, ISO 1000!", [3, 33, 21, 34, 38, 39, 19, 40, 41, 42, 20, 4]),
        ("Caf\u{e9} na\u{ef}ve r\u{e9}sum\u{e9}", [3, 43, 44, 45, 4]),
        ("\u{76f4}\u{4e2d}\u{6587} camera", [3, 46, 47, 48, 8, 4]),
        ("  \u{9}\u{a}The\u{a0}camera\u{2003}on  ", [3, 6, 8, 16, 4]),
        ("O-GPS1 (pixel mapping)", [3, 53, 21, 54, 55, 22, 49, 50, 23, 4]),
        ("f/2.8 +1EV \u{d7}2 90\u{b0} 100%", [3, 72, 71, 73, 18, 2, 78, 2, 2, 2, 41, 70, 4]),
        ("\u{fc}ber \u{dc}ber UBER", [3, 90, 90, 90, 4]),
        ("\u{3a9}\u{3a3}\u{3c3}", [3, 91, 93, 93, 4]),
        ("Zebra xyz unknownword", [3, 2, 2, 2, 4]),
        ("a\u{0}b\u{fffd}c\u{200b}d", [3, 2, 4]),
        ("\u{25b6} Settings menu", [3, 101, 102, 100, 4]),
        ("it's \"my\" WB", [3, 95, 24, 37, 25, 96, 25, 99, 4]),
        (String(repeating: "x", count: 101), [3, 2, 4]),
        (String(repeating: "xx", count: 30), [3, 87, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 88, 4]),
        ("\u{fb01} ligature", [3, 2, 2, 4]),
        ("I\u{307} dotted", [3, 14, 2, 4]),
        ("AF.S", [3, 36, 18, 37, 4]),
        ("", [3, 4]),
        ("   ", [3, 4]),
        ("e\u{301}v", [3, 77, 4]),
        ("the" + String(repeating: " the", count: 600), [Int32(3)] + [Int32](repeating: 6, count: 510) + [Int32(4)]),
    ]

    /// model.safetensors of the tiny model, as Hugging Face writes it
    /// (with position_ids and the pooler, which the encoder skips).
    static var weights: Data {
        Data(base64Encoded: weightsBase64, options: .ignoreUnknownCharacters)!
    }

    /// The first token's vector from the reference model, for each text.
    static let encoderCases: [(text: String, ids: [Int32], vector: [Float])] = [
        ("How do I turn on Astrotracer?",
         [3, 12, 13, 14, 15, 16, 9, 10, 17, 4],
         [1.3764238, 0.040493369, -0.026177477, 0.41710255, -1.1030713, -2.0295134, 0.15653932, 0.4430168, 0.55279773, -0.14963695, -1.3402426, -0.35476768, -0.83995759, 0.50062871, 1.2351866, 1.7233174]),
        ("Represent this sentence for searching relevant passages: photograph stars without trails",
         [3, 60, 61, 62, 63, 64, 65, 66, 67, 56, 57, 58, 59, 4],
         [1.5359874, 0.21316722, 0.11182033, 0.76638019, -0.68463093, -2.2736175, -0.12811938, -0.019548535, 1.2188284, -0.47128394, -1.0365732, -0.37026376, -0.84427905, -0.16881761, 1.1553067, 0.9751761]),
        ("shutter bulb",
         [3, 51, 52, 4],
         [0.96162504, 0.11039209, -0.077382408, 0.41647309, -0.20274271, -2.7446764, -0.35247388, 0.024046019, 1.4056543, -0.2079123, -0.74767506, -0.14093381, -0.58355319, -0.35739329, 1.1252781, 1.8017993]),
        ("K-1 Mark II, ISO 1000!",
         [3, 33, 21, 34, 38, 39, 19, 40, 41, 42, 20, 4],
         [0.89389789, -0.54479921, 0.39160919, 0.7968502, -1.0651789, -1.377147, -1.0889771, -0.24246848, 0.25987253, -0.33982024, -0.067294002, -0.057822973, -0.72637808, 1.6139861, 1.2115552, 0.86160588]),
    ]

    private static let weightsBase64 = """
    yA8AAAAAAAB7Il9fbWV0YWRhdGFfXyI6eyJmb3JtYXQiOiJwdCJ9LCJlbWJlZGRpbmdzLnBvc2l0aW9uX2lkcyI6eyJkdHlwZSI6
    Ikk2NCIsInNoYXBlIjpbMSw2NF0sImRhdGFfb2Zmc2V0cyI6WzAsNTEyXX0sImVtYmVkZGluZ3MuTGF5ZXJOb3JtLmJpYXMiOnsi
    ZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2XSwiZGF0YV9vZmZzZXRzIjpbNTEyLDU3Nl19LCJlbWJlZGRpbmdzLkxheWVyTm9ybS53
    ZWlnaHQiOnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2XSwiZGF0YV9vZmZzZXRzIjpbNTc2LDY0MF19LCJlbWJlZGRpbmdzLnBv
    c2l0aW9uX2VtYmVkZGluZ3Mud2VpZ2h0Ijp7ImR0eXBlIjoiRjMyIiwic2hhcGUiOls2NCwxNl0sImRhdGFfb2Zmc2V0cyI6WzY0
    MCw0NzM2XX0sImVtYmVkZGluZ3MudG9rZW5fdHlwZV9lbWJlZGRpbmdzLndlaWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpb
    MiwxNl0sImRhdGFfb2Zmc2V0cyI6WzQ3MzYsNDg2NF19LCJlbWJlZGRpbmdzLndvcmRfZW1iZWRkaW5ncy53ZWlnaHQiOnsiZHR5
    cGUiOiJGMzIiLCJzaGFwZSI6WzEwMywxNl0sImRhdGFfb2Zmc2V0cyI6WzQ4NjQsMTE0NTZdfSwiZW5jb2Rlci5sYXllci4wLmF0
    dGVudGlvbi5vdXRwdXQuTGF5ZXJOb3JtLmJpYXMiOnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2XSwiZGF0YV9vZmZzZXRzIjpb
    MTE0NTYsMTE1MjBdfSwiZW5jb2Rlci5sYXllci4wLmF0dGVudGlvbi5vdXRwdXQuTGF5ZXJOb3JtLndlaWdodCI6eyJkdHlwZSI6
    IkYzMiIsInNoYXBlIjpbMTZdLCJkYXRhX29mZnNldHMiOlsxMTUyMCwxMTU4NF19LCJlbmNvZGVyLmxheWVyLjAuYXR0ZW50aW9u
    Lm91dHB1dC5kZW5zZS5iaWFzIjp7ImR0eXBlIjoiRjMyIiwic2hhcGUiOlsxNl0sImRhdGFfb2Zmc2V0cyI6WzExNTg0LDExNjQ4
    XX0sImVuY29kZXIubGF5ZXIuMC5hdHRlbnRpb24ub3V0cHV0LmRlbnNlLndlaWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpb
    MTYsMTZdLCJkYXRhX29mZnNldHMiOlsxMTY0OCwxMjY3Ml19LCJlbmNvZGVyLmxheWVyLjAuYXR0ZW50aW9uLnNlbGYua2V5LmJp
    YXMiOnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2XSwiZGF0YV9vZmZzZXRzIjpbMTI2NzIsMTI3MzZdfSwiZW5jb2Rlci5sYXll
    ci4wLmF0dGVudGlvbi5zZWxmLmtleS53ZWlnaHQiOnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2LDE2XSwiZGF0YV9vZmZzZXRz
    IjpbMTI3MzYsMTM3NjBdfSwiZW5jb2Rlci5sYXllci4wLmF0dGVudGlvbi5zZWxmLnF1ZXJ5LmJpYXMiOnsiZHR5cGUiOiJGMzIi
    LCJzaGFwZSI6WzE2XSwiZGF0YV9vZmZzZXRzIjpbMTM3NjAsMTM4MjRdfSwiZW5jb2Rlci5sYXllci4wLmF0dGVudGlvbi5zZWxm
    LnF1ZXJ5LndlaWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpbMTYsMTZdLCJkYXRhX29mZnNldHMiOlsxMzgyNCwxNDg0OF19
    LCJlbmNvZGVyLmxheWVyLjAuYXR0ZW50aW9uLnNlbGYudmFsdWUuYmlhcyI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpbMTZdLCJk
    YXRhX29mZnNldHMiOlsxNDg0OCwxNDkxMl19LCJlbmNvZGVyLmxheWVyLjAuYXR0ZW50aW9uLnNlbGYudmFsdWUud2VpZ2h0Ijp7
    ImR0eXBlIjoiRjMyIiwic2hhcGUiOlsxNiwxNl0sImRhdGFfb2Zmc2V0cyI6WzE0OTEyLDE1OTM2XX0sImVuY29kZXIubGF5ZXIu
    MC5pbnRlcm1lZGlhdGUuZGVuc2UuYmlhcyI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpbMzJdLCJkYXRhX29mZnNldHMiOlsxNTkz
    NiwxNjA2NF19LCJlbmNvZGVyLmxheWVyLjAuaW50ZXJtZWRpYXRlLmRlbnNlLndlaWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBl
    IjpbMzIsMTZdLCJkYXRhX29mZnNldHMiOlsxNjA2NCwxODExMl19LCJlbmNvZGVyLmxheWVyLjAub3V0cHV0LkxheWVyTm9ybS5i
    aWFzIjp7ImR0eXBlIjoiRjMyIiwic2hhcGUiOlsxNl0sImRhdGFfb2Zmc2V0cyI6WzE4MTEyLDE4MTc2XX0sImVuY29kZXIubGF5
    ZXIuMC5vdXRwdXQuTGF5ZXJOb3JtLndlaWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpbMTZdLCJkYXRhX29mZnNldHMiOlsx
    ODE3NiwxODI0MF19LCJlbmNvZGVyLmxheWVyLjAub3V0cHV0LmRlbnNlLmJpYXMiOnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2
    XSwiZGF0YV9vZmZzZXRzIjpbMTgyNDAsMTgzMDRdfSwiZW5jb2Rlci5sYXllci4wLm91dHB1dC5kZW5zZS53ZWlnaHQiOnsiZHR5
    cGUiOiJGMzIiLCJzaGFwZSI6WzE2LDMyXSwiZGF0YV9vZmZzZXRzIjpbMTgzMDQsMjAzNTJdfSwiZW5jb2Rlci5sYXllci4xLmF0
    dGVudGlvbi5vdXRwdXQuTGF5ZXJOb3JtLmJpYXMiOnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2XSwiZGF0YV9vZmZzZXRzIjpb
    MjAzNTIsMjA0MTZdfSwiZW5jb2Rlci5sYXllci4xLmF0dGVudGlvbi5vdXRwdXQuTGF5ZXJOb3JtLndlaWdodCI6eyJkdHlwZSI6
    IkYzMiIsInNoYXBlIjpbMTZdLCJkYXRhX29mZnNldHMiOlsyMDQxNiwyMDQ4MF19LCJlbmNvZGVyLmxheWVyLjEuYXR0ZW50aW9u
    Lm91dHB1dC5kZW5zZS5iaWFzIjp7ImR0eXBlIjoiRjMyIiwic2hhcGUiOlsxNl0sImRhdGFfb2Zmc2V0cyI6WzIwNDgwLDIwNTQ0
    XX0sImVuY29kZXIubGF5ZXIuMS5hdHRlbnRpb24ub3V0cHV0LmRlbnNlLndlaWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpb
    MTYsMTZdLCJkYXRhX29mZnNldHMiOlsyMDU0NCwyMTU2OF19LCJlbmNvZGVyLmxheWVyLjEuYXR0ZW50aW9uLnNlbGYua2V5LmJp
    YXMiOnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2XSwiZGF0YV9vZmZzZXRzIjpbMjE1NjgsMjE2MzJdfSwiZW5jb2Rlci5sYXll
    ci4xLmF0dGVudGlvbi5zZWxmLmtleS53ZWlnaHQiOnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2LDE2XSwiZGF0YV9vZmZzZXRz
    IjpbMjE2MzIsMjI2NTZdfSwiZW5jb2Rlci5sYXllci4xLmF0dGVudGlvbi5zZWxmLnF1ZXJ5LmJpYXMiOnsiZHR5cGUiOiJGMzIi
    LCJzaGFwZSI6WzE2XSwiZGF0YV9vZmZzZXRzIjpbMjI2NTYsMjI3MjBdfSwiZW5jb2Rlci5sYXllci4xLmF0dGVudGlvbi5zZWxm
    LnF1ZXJ5LndlaWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpbMTYsMTZdLCJkYXRhX29mZnNldHMiOlsyMjcyMCwyMzc0NF19
    LCJlbmNvZGVyLmxheWVyLjEuYXR0ZW50aW9uLnNlbGYudmFsdWUuYmlhcyI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpbMTZdLCJk
    YXRhX29mZnNldHMiOlsyMzc0NCwyMzgwOF19LCJlbmNvZGVyLmxheWVyLjEuYXR0ZW50aW9uLnNlbGYudmFsdWUud2VpZ2h0Ijp7
    ImR0eXBlIjoiRjMyIiwic2hhcGUiOlsxNiwxNl0sImRhdGFfb2Zmc2V0cyI6WzIzODA4LDI0ODMyXX0sImVuY29kZXIubGF5ZXIu
    MS5pbnRlcm1lZGlhdGUuZGVuc2UuYmlhcyI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpbMzJdLCJkYXRhX29mZnNldHMiOlsyNDgz
    MiwyNDk2MF19LCJlbmNvZGVyLmxheWVyLjEuaW50ZXJtZWRpYXRlLmRlbnNlLndlaWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBl
    IjpbMzIsMTZdLCJkYXRhX29mZnNldHMiOlsyNDk2MCwyNzAwOF19LCJlbmNvZGVyLmxheWVyLjEub3V0cHV0LkxheWVyTm9ybS5i
    aWFzIjp7ImR0eXBlIjoiRjMyIiwic2hhcGUiOlsxNl0sImRhdGFfb2Zmc2V0cyI6WzI3MDA4LDI3MDcyXX0sImVuY29kZXIubGF5
    ZXIuMS5vdXRwdXQuTGF5ZXJOb3JtLndlaWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpbMTZdLCJkYXRhX29mZnNldHMiOlsy
    NzA3MiwyNzEzNl19LCJlbmNvZGVyLmxheWVyLjEub3V0cHV0LmRlbnNlLmJpYXMiOnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2
    XSwiZGF0YV9vZmZzZXRzIjpbMjcxMzYsMjcyMDBdfSwiZW5jb2Rlci5sYXllci4xLm91dHB1dC5kZW5zZS53ZWlnaHQiOnsiZHR5
    cGUiOiJGMzIiLCJzaGFwZSI6WzE2LDMyXSwiZGF0YV9vZmZzZXRzIjpbMjcyMDAsMjkyNDhdfSwicG9vbGVyLmRlbnNlLmJpYXMi
    OnsiZHR5cGUiOiJGMzIiLCJzaGFwZSI6WzE2XSwiZGF0YV9vZmZzZXRzIjpbMjkyNDgsMjkzMTJdfSwicG9vbGVyLmRlbnNlLndl
    aWdodCI6eyJkdHlwZSI6IkYzMiIsInNoYXBlIjpbMTYsMTZdLCJkYXRhX29mZnNldHMiOlsyOTMxMiwzMDMzNl19fSAgICAgIAAA
    AAAAAAAAAQAAAAAAAAACAAAAAAAAAAMAAAAAAAAABAAAAAAAAAAFAAAAAAAAAAYAAAAAAAAABwAAAAAAAAAIAAAAAAAAAAkAAAAA
    AAAACgAAAAAAAAALAAAAAAAAAAwAAAAAAAAADQAAAAAAAAAOAAAAAAAAAA8AAAAAAAAAEAAAAAAAAAARAAAAAAAAABIAAAAAAAAA
    EwAAAAAAAAAUAAAAAAAAABUAAAAAAAAAFgAAAAAAAAAXAAAAAAAAABgAAAAAAAAAGQAAAAAAAAAaAAAAAAAAABsAAAAAAAAAHAAA
    AAAAAAAdAAAAAAAAAB4AAAAAAAAAHwAAAAAAAAAgAAAAAAAAACEAAAAAAAAAIgAAAAAAAAAjAAAAAAAAACQAAAAAAAAAJQAAAAAA
    AAAmAAAAAAAAACcAAAAAAAAAKAAAAAAAAAApAAAAAAAAACoAAAAAAAAAKwAAAAAAAAAsAAAAAAAAAC0AAAAAAAAALgAAAAAAAAAv
    AAAAAAAAADAAAAAAAAAAMQAAAAAAAAAyAAAAAAAAADMAAAAAAAAANAAAAAAAAAA1AAAAAAAAADYAAAAAAAAANwAAAAAAAAA4AAAA
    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
    1LK5vV7dLL5AZue98ORtPqq0Fz/hR40+JVP9PmL2Gb5N4fE+beIhPklo7T5l1M29ol71vGQD1D5ccS0+JBVJPRxlXL5t8gy8BFE4
    PlGedD4daza+67nUvSlVBz7slqu+THecPjDkAT0Zwaq7Ndw1v5hb7b6Pj6C+6EdOvtB/m742ov89+92ePBTnrr05gx6/SjzoPkcf
    Ur07cDA+3UhavswPYbytxEk+b4ZTPSt4mz6ZZQW9HfYMP9QqDL+l/xW+l3aTPkeRN72NxwC+46oGv2fWsj7OJxm/4g4ZPrL0OT0y
    9mQ+ZoHmPvRmbr4bwpe+nAS8vVXzB7/aMX0+s6IFvnlXXj3YSrG+oJjDPHjLSL4IAAC9XnWmvrS7mz4TSja+Da1Iv8d7UD6KjIm9
    eBOFvh3bQT+VmW+81SfavgG2Tr53zMg9/jTevfkZtj48/J4+6NRzvgTBTTy5hC4+z1kZvhzuDL61Tnw+w3PPPVSD1L5Q5ym+ZIQy
    vp7Ga710oFa+fojdPmF8oL4UsqW+hzqUPbNcNb/60aa+M8NSPkbo1b7UcI2+quK0Pr3WFj53MCc9LyyCPTBRf77gf+092yvZvWLI
    ND/qQxQ+alQGvtEZVr2mBsK8RrTjvud9ib6jT94+fQrQvnpMLb79BIo+NYP5Pjy0ob4WScQ+anIOvnfX9j7YVBg+j6BuvW+NZj7q
    xC8+l9mBvr5nKD/AE+m9kL3BPlAgKb6x3A2/cBujvrEkfr1QP0U+UQIMP6afBj1Ov9u9xKS3vtdJTTx/ODI9jMwtv1Ga1z7aQJ0+
    N900P/Bhk74p3QQ9TRSNvAWL377aeoS+AHWNvoi36j1Gzws+a9/UPmtFBr4f+8++rvkDPjEbYD0S3UA+2/HNPvN8Jr7+UGQ+AsOX
    vq+hfz04XzM+qHFpvbLUBj3mnte+MyBAvr8uUz2Ycry+UyyBvvAxNj+T+JY9lZN/vp3Ror5Ttcc+JjhVv+dz2r1cvA0+6ixDvm++
    BD7V77i+fxFAvQ4/4bxHuzy9XOOCPLDdDL3n9pg+zNgavqspPb6A2BC+SxDkvakg977EsCK/udPfvhBGbj3GVGe+c7FEvm3TTz9a
    Hp4+IdKwveTyYb55t7U+sxKMvp5moD6PZh8+YNy9Pvytf76yLXY+hO8Ovx7nQL0G7o8+Hq8WPoODGr8YNkE+Lq7bPXpOCb2u5om+
    hqIhvnDiXL4jj4w+mekFPrlOnD6gnys+xB/gvtLL9zsgBx0/GMu3vhf7jj0aRni+D9OYvigyCD17x3Q+26U+Pkbg6D18CYA+aSoK
    v2SWQz7aP4w9WqK5vWaV4L3UuZO+uH6mPkFQgL5xL/2+080vvW5HU77W/T+9xIzTPkyinb2EXuQ7eHIfP4Qv576F+pA9FwiaPntX
    5z4+IBo/ArByvkNBBT7cKHC9TvFCvg50i75dsQe/TQhtPZhOSD7e8rG+p1osPgttSb7N+LC+dShXv8TrjT7T6Ss+Y1ICvpusIL4D
    CN6+1U6+PQMwnb2gZAs+xlGFu4sO776H7Qe/zVZOPa0ECb+jutA9FINnPqTj3742gy0+a3OHuuDsCT7AQGa+LBDjvBGZ9D3ocQQ/
    sXEwPnrYED45DNu+EpiMPXQPiL7VXxG9EVKUPfiwiT7/yS8+yBRvPR5NkrzsrsY+DoyXvkt2sTqXH9w+LNWKvWlafT7ZjHU+/W0V
    P9uftD7dawK/pUyou90trD3aSYE+gv66PcdYCz8KipA+BZDEvpbVVL6njiC/7CsGP43ER70keo29wWcKv3gWKr6yOtQ96+kCvoHY
    Lr6aSoO+y/QOP5+XXb47G+i+iTRZvrOaJ76VGoi9CoW9vZVB074VrAa+BISMPcte675q4A8/mZHvPqZAHL8StFG+WiuGPg0dqT42
    s/8+zrYSv50hz76Ehn2+rmPePQOWz74HFoE9XfCgPZz9GT62fPm++A4cOpOoi70m8yy+An2zPo/qB74bj9Q+xhZqvg6C8T5zuOE+
    izOZvu6b8zxKT389B6izvgdwMT700+095XuovscDCz19Xn0+Z2KXvQdyV758YPI+C/Sxvs+QlD1oNbk+5fxkPrOBH7/C/Bi+KqCz
    vcVyKL3DOiQ+EPEOPm6GSTvTPos9ts6PPomjvT5QNRa/+6IhP+a0TL6oJUg+0KUFvyAULr4dNL++qfqePvQ9jj6618o8k9Kjvasz
    Hz5Cro2+WN8ovusBcL7MqWk+qtEUvMr1v75wFJ094sUMPmPw3D4EtS2+k6qhPUUxLD94+ci9eZ7uvf5a5D2veRO+FYOlvOFjQL7+
    BU6+KoSBPtts6L0EmZ2+T9+YvXhfOb174Vg9ptGcPlIOBj/Eobu+J9lDvQ1tC78zwU49/eAlPq6jRb7uIJu+ZOStvnvAAL/khU8+
    1DEFP1ynq74VeAU/qIygvYiX0r5etS0+YJBcPqaFwD0+VNG9DfX6PhHbEb6g6S0+9nI8PjcPh75b7Q6/Wv0Mv+sfFb7qNcM94tUO
    v031a74nS+Y+AUIZv2l97j15l6g9qX5mPoYX376VesQ92v3ZvrYWrj6vBZC+VDO2PXh3h76BPoK6Zon/voNtfj1ozgw+kMk6vCBC
    5D6Eedk9jR1oPgep+T2shBE/VzuDvqeb/r0emOa9P1ZPPobDgj1d12I+L+UYPUCoLL7Ig2q8NpraPVoCOb/85ss+LFlKvseyB74A
    FGU9ITjLvexK7r45Lbu99/bNPjJXmT4POrc+3XQ/vo+qq73z5Zs+ud3fPviJfj9CgzA/XqHKPr3itT+ynwU/ZGOPPxqNoT/2ef4/
    3V2GP4oJdT8VMZE/qEiTP34TtD8XeZo/BcVCP0DjsT65M7Q9yVJYvusQ3T4SUdC+rnV2PdJYaL4YKou+q2UDP0v3Uj1iNGe9Vqpp
    PhG+eL5fRem9XhhKvpzYHD8p29A9FEtdPoh/m75DiB69wrCjPgGq7b7BtE4+rxlbPYMxYb6HtJs+u9nzPs8LnD6tfag+xkaAvFQ/
    /j2cnKm+0uNDvhVtoz5qTb2+I5RAvv2HQL2EqwS+AuEVvW2qFD+TBUK+sYOXvvSLTT5q1Qc+SgahvY2tr77otxi/t5A4PtKtG7+8
    yT29W8wdP/Djwb7TPPm9Y8RDPnC1xr3Aaio/AIO+vY0KlD1GVbS8QY35viqkAzu7aqS8e/rVPfUhYb+41NK+APldvU4ULz54HkS+
    DOSlPqjHHD7J1b2+k0lFPhQzuj4Hdzs+rweDvjDcH78bRpG+QwwAP7y7vj3cXn6+OTkQvWMT+L50TP89wiOgvixD3T3qrjI+feNQ
    PnbRDz44tPI+Bf8SP9taOj7LrIY+Xzj1PTJIIT4v58k9thDOPgtaob4WJdM9ScIvP5Jsjr4fuyq+JL/kvYpUpb2Z+WM9nh/5PdLQ
    ST6RvQU+t6M0P8h6nD5yEuU+VL4xvmkVjb6UhkC/I9LhPLdKSz1aHt48/H/Fvk80WL/Jt8K+GTN4vY2KFr4125g85BcBv/T7fT7h
    tpu+/bWnPmChMD8GqMq+7knyPineIL4QmRy/HA0ivQyH/b2gUok+HZxVvhzNGj+yYpO+Cqv4vb9PbD5+jcm9Xy69PUrp0D4URZU+
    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
    """
}
