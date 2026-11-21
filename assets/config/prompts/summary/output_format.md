Output format (this overrides any earlier formatting instruction): reply with one JSON object and nothing else — no markdown, no code fence, no text before or after it. Shape:
{"overview": "<1–3 sentences>", "points": ["<key point>", ...], "decisions": ["<decision>", ...], "actions": [{"owner": "<speaker name or null>", "text": "<what to do>"}, ...], "gist": "<one sentence>"}
Use the speakers' names exactly as they appear in the transcript. Leave a list empty rather than inventing content.
The "gist" is {{gist_style}}.
