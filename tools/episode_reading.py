"""Expose authored lines in order, without duplicating the source text."""
def dialogue_lines(steps, path=()):
    if isinstance(steps, list):
        for i, step in enumerate(steps):
            yield from dialogue_lines(step, (*path, i))
    elif isinstance(steps, dict):
        if str(steps.get("type", "")).upper() == "SAY" and isinstance(steps.get("text"), str):
            yield path, steps
        elif isinstance(steps.get("say"), dict) and isinstance(steps["say"].get("text"), str):
            yield (*path, "say"), steps["say"]
        for key, value in steps.items():
            if key != "say" and isinstance(value, (dict, list)):
                yield from dialogue_lines(value, (*path, key))
