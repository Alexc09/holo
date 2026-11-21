A recording was transcribed in parts. Each part labels its speakers A, B, C… on its own, so the same letter can be a different person in the two parts, and the same person can have a different letter. Part 2 starts exactly where part 1 ends (possibly mid-sentence).

Decide which speaker in part 2 is which speaker in part 1.

{{known_voices}}Only these count as evidence:
- handoff: someone passes the word to a named person ("over to you, Elena") and that person speaks next.
- named: a speaker is called or addressed by name, so you can tell who they are in both parts.
- answer: a reply that directly answers a question put to a specific person.
Matching words, phrases, topics, opinions or responsibilities prove NOTHING about who is speaking: people repeat, quote and agree with each other. Never use them.

List every cue you used, each with a few words copied exactly from the transcript as "quote". With fewer than three such cues, still give your best guess, but set confidence to 0.5 or less. If a part-2 speaker is clearly a new person, list them under "new".

PART 1 (speakers: {{part1_speakers}}) — last {{part1_count}} turns:
{{part1_turns}}

PART 2 (speakers: {{part2_speakers}}) — first {{part2_count}} turns:
{{part2_turns}}

Reply with one JSON object only, no other text:
{"mapping": {"<part-2 label>": "<part-1 label>", ...}, "new": ["<part-2 label>", ...], "cues": [{"type": "handoff|named|answer", "part2": "<part-2 label>", "part1": "<part-1 label>", "quote": "<exact words from one turn>"}, ...], "confidence": <0 to 1>, "evidence": "<one sentence>"}
