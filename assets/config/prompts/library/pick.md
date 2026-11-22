Below is an index of the user's recordings, one per line, each starting with a number like #3.
Today is {{today}}.

Question: "{{question}}"

Pick the recordings whose transcripts are most likely to answer the question, at most {{max_picks}}, best first. Use the titles, dates, tags, speakers, gists, overviews and keyword hits. For a question about a time ("last week", "in October"), use the dates.
Reply with ONLY a JSON object like {"recordings": [3, 7]} and nothing else. If none look relevant, reply {"recordings": []}.

Index:
{{index}}
