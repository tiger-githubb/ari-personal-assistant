import datetime as dt
import html
import re
from dataclasses import dataclass

from .core import PRIVATE, safe_text, slug

EXTENSIONS = {".txt", ".md", ".srt", ".vtt"}
MAX_BYTES = 12 * 1024 * 1024
MAX_PASSAGE = 1600
HEADER = {
    "id": "id",
    "titre": "title",
    "title": "title",
    "date": "date",
    "projet": "project",
    "project": "project",
    "participants": "participants",
    "client": "client",
    "type": "kind",
    "sujets": "topics",
    "topics": "topics",
}
ISO_DATE = re.compile(r"(\d{4}-\d{2}-\d{2})(?=$|[^\d])")
CUE_TIME = re.compile(r"^\s*((?:\d{1,3}:)?\d{2}:\d{2}[,.]\d{3})\s+-->")
TEXT_TIME = re.compile(
    r"^\s*\[?((?:\d{1,3}:)?\d{2}:\d{2})(?:[,.]\d{3})?\]?\s+(?:[-–]\s+)?"
)
VOICE = re.compile(r"<v(?:\.[^\s>]+)?\s+([^>]+)>", re.IGNORECASE)
TAGS = re.compile(r"</?(?:v|i|b|u|c|ruby|rt|lang)(?:[.\s][^>]*)?>", re.IGNORECASE)
SPEAKER = re.compile(r"^\s*([\w][\w .’'()-]{0,47}):\s+(.+)$", re.UNICODE)
UNSAFE_MARKDOWN = re.compile(r"[<>{}\[\]|`#]")
TASK_DUE = re.compile(
    r"\b(?:avant(?: le)?|au plus tard(?: le)?|pour(?: le)?|d'ici|by|due)\s+"
    r"(\d{4}-\d{2}-\d{2}|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|demain)\b",
    re.IGNORECASE,
)
DAYS = ("lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche")
TRAILING_DUE = re.compile(
    r"\b(lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|demain)\s*[.!]?$",
    re.IGNORECASE,
)
COMMITMENT = re.compile(
    r"\b(?:je m.engage|je m.en charge|je vais|c.est moi qui|"
    r"je [\w’'-]+rai|nous [\w’'-]+rons|(?:enverra|relancera|préparera|livrera|contactera)|"
    r"I will|I.ll|I commit to|I.ll take care of)\b",
    re.IGNORECASE,
)
PROPOSAL = re.compile(
    r"^\s*(?:[^.!?]{1,48}:\s*)?(?:je propose|on pourrait|est-ce|pourquoi ne pas|"
    r"il faudrait|sugg[eè]re|we could|I suggest|should we)\b",
    re.IGNORECASE,
)
DECISION = re.compile(
    r"^(?:(?:on a|nous avons|j.ai) (?:finalement )?(?:décidé|validé|retenu|tranché)|"
    r"nous validons|on part sur|il est convenu|décision confirmée|c.est validé)\b",
    re.IGNORECASE,
)
REASON = re.compile(
    r"\b(?:parce que|puisque|en raison|afin de|condition|prérequis|nécessaire|"
    r"dépend de|tant que|attendre)\b",
    re.IGNORECASE,
)
FIRST_ACTION = re.compile(
    r"^(?:je (?:m’engage à|m'engage à|vais)|I will|I’ll|I'll)\s+(.+)$", re.IGNORECASE
)
FUTURE_ACTION = re.compile(r"^je ([\w’'-]+rai)\s+(.+)$", re.IGNORECASE)
SCHEDULED_ACTION = re.compile(
    r"^je (?:(?:te|vous|le|la|leur|les) )?"
    r"(relance|appelle|contacte|prépare|livre|partage|envoie|transmets)\s+(.+)$",
    re.IGNORECASE,
)
ACTION_INFINITIVES = {
    "relance": "relancer",
    "appelle": "appeler",
    "contacte": "contacter",
    "prépare": "préparer",
    "livre": "livrer",
    "partage": "partager",
    "envoie": "envoyer",
    "transmets": "transmettre",
}
IRREGULAR_ACTIONS = {
    "enverrai": "envoyer",
    "ferai": "faire",
    "prendrai": "prendre",
    "transmettrai": "transmettre",
    "répondrai": "répondre",
}


@dataclass(frozen=True)
class Segment:
    line: int
    time_ms: int | None
    speaker: str
    text: str

    @property
    def key(self):
        line = f"l-{self.line}"
        return line if self.time_ms is None else f"t-{self.time_ms}-{line}"

    @property
    def body(self):
        return f"{self.speaker} : {self.text}" if self.speaker else self.text


def label(value, width=120):
    return safe_text(UNSAFE_MARKDOWN.sub("", value), width)


def labels(value):
    return tuple(
        dict.fromkeys(filter(None, (label(v, 60) for v in re.split(r"[,;]", value))))
    )


def header(text):
    numbered = list(enumerate(text.splitlines(), 1))
    metadata = {}
    start = next(
        (i for i, (_, line) in enumerate(numbered) if line.strip()), len(numbered)
    )
    if start == len(numbered):
        return metadata, []
    if numbered[start][1].strip() == "---":
        end = next(
            (
                i
                for i in range(start + 1, len(numbered))
                if numbered[i][1].strip() == "---"
            ),
            None,
        )
        if end is not None:
            for _, line in numbered[start + 1 : end]:
                name, _, value = line.partition(":")
                if key := HEADER.get(slug(name)):
                    metadata[key] = value.strip().strip('"').strip("'")
            return metadata, numbered[end + 1 :]
    cursor = start
    while cursor < len(numbered):
        _, line = numbered[cursor]
        name, delimiter, value = line.partition(":")
        key = HEADER.get(slug(name)) if delimiter else None
        if key is None:
            break
        metadata[key] = value.strip().strip('"').strip("'")
        cursor += 1
    if cursor < len(numbered) and numbered[cursor][1].startswith("# "):
        metadata.setdefault("title", numbered[cursor][1][2:])
        cursor += 1
    return metadata, numbered[cursor:]


def milliseconds(value):
    clock, fraction = re.split("[.,]", value)
    total = 0
    for part in clock.split(":"):
        total = total * 60 + int(part)
    return total * 1000 + int(fraction)


def captions(lines):
    cue = None
    for number, text in lines:
        if match := CUE_TIME.match(text):
            if cue and cue[2]:
                yield caption(*cue)
            cue = (number, milliseconds(match[1]), [])
        elif cue:
            if text.strip():
                cue[2].append(text.strip())
            else:
                if cue[2]:
                    yield caption(*cue)
                cue = None
    if cue and cue[2]:
        yield caption(*cue)


def caption(line, time_ms, content):
    text = " ".join(content)
    match = VOICE.search(text)
    speaker = label(match[1], 48) if match else ""
    text = html.unescape(TAGS.sub("", text)).strip()
    if not speaker and (match := SPEAKER.fullmatch(text)):
        speaker, text = label(match[1], 48), match[2]
    return Segment(line, time_ms, speaker, text)


def paragraphs(lines):
    current = None
    speaker = ""
    for number, line in lines:
        text = line.strip()
        mark = TEXT_TIME.match(text)
        time_ms = None
        if mark:
            time_ms = milliseconds(mark[1] + ".000")
            text = text[mark.end() :]
        match = SPEAKER.fullmatch(text)
        if current and (not text or match or mark):
            yield current
            current = None
        if match:
            speaker, text = label(match[1], 48), match[2]
        if text:
            if current and len(current.text) + len(text) <= MAX_PASSAGE:
                current = Segment(
                    current.line, current.time_ms, speaker, f"{current.text}\n{text}"
                )
            else:
                if current:
                    yield current
                current = Segment(number, time_ms, speaker, text)
        else:
            speaker = ""
    if current:
        yield current


def chunks(segments):
    pending = None
    for segment in segments:
        if not segment.text:
            continue
        if (
            pending
            and segment.time_ms is not None
            and pending.time_ms is not None
            and segment.time_ms - pending.time_ms <= 45000
            and segment.speaker == pending.speaker
            and len(segment.text) + len(pending.text) < MAX_PASSAGE
        ):
            pending = Segment(
                pending.line,
                pending.time_ms,
                pending.speaker,
                f"{pending.text} {segment.text}",
            )
            continue
        if pending:
            yield pending
        pending = segment
    if pending:
        yield pending


def date_for(value, filename, modified_at):
    for text, origin in ((value, "transcription"), (filename, "nom du fichier")):
        if match := ISO_DATE.match(text):
            try:
                return dt.date.fromisoformat(match[1]).isoformat(), origin
            except ValueError:
                pass
    return (
        dt.datetime.fromtimestamp(modified_at).astimezone().date().isoformat(),
        "date du fichier",
    )


def read_document(path, directory, stat):
    if stat.st_size > MAX_BYTES:
        raise ValueError("transcription trop volumineuse")
    text = path.read_text(encoding="utf-8-sig")
    if PRIVATE.search(text):
        return None
    meta, lines = header(text)
    date, origin = date_for(meta.get("date", ""), path.stem, stat.st_mtime)
    segments = tuple(
        chunks(
            captions(lines)
            if path.suffix.lower() in {".srt", ".vtt"}
            else paragraphs(lines)
        )
    )
    if not segments:
        raise ValueError("transcription vide ou format invalide")
    participants = (
        *labels(meta.get("participants", "")),
        *(s.speaker for s in segments),
    )
    title = ISO_DATE.sub("", path.stem, count=1).strip(" _-")
    return (
        text,
        {
            "id": label(meta.get("id", ""), 100),
            "title": label(meta.get("title", "") or title.replace("_", " ")),
            "date": date,
            "date_origin": origin,
            "project": label(
                meta.get("project", "")
                or (path.parent.name if path.parent != directory else "")
            ),
            "participants": list(dict.fromkeys(filter(None, participants)))[:32],
            "client": label(meta.get("client", ""), 60),
            "kind": label(meta.get("kind", ""), 50) or "Échange",
            "topics": list(labels(meta.get("topics", "")))[:12],
        },
        segments,
    )


def position(key):
    if match := re.fullmatch(r"t-(\d+)-l-\d+", key):
        seconds = int(match[1]) // 1000
        minute, second = divmod(seconds, 60)
        hour, minute = divmod(minute, 60)
        return f"{hour:02d}:{minute:02d}:{second:02d}"
    match = re.match(r"l-(\d+)", key)
    return f"l. {match[1]}" if match else ""


def task_due(evidence, date, date_origin):
    match = TASK_DUE.search(evidence) or TRAILING_DUE.search(evidence)
    if not match:
        return ""
    raw = match[1].casefold()
    if raw not in (*DAYS, "demain"):
        try:
            return dt.date.fromisoformat(raw).isoformat()
        except ValueError:
            return ""
    if date_origin == "date du fichier":
        return raw
    day = dt.date.fromisoformat(date)
    delta = 1 if raw == "demain" else (DAYS.index(raw) - day.weekday()) % 7
    return (day + dt.timedelta(days=delta)).isoformat()


def spoken_text(evidence):
    return evidence.split(" : ", 1)[-1].strip()


def task_action(evidence):
    text = spoken_text(evidence)
    if match := FIRST_ACTION.match(text):
        return label(match[1].rstrip(". "), 150)
    if match := FUTURE_ACTION.match(text):
        future = match[1].casefold()
        verb = IRREGULAR_ACTIONS.get(future)
        if verb is None and future.endswith(("erai", "irai")):
            verb = future[:-2]
        if verb:
            return label(f"{verb} {match[2].rstrip('. ')}", 150)
    if (match := SCHEDULED_ACTION.match(text)) and (
        TASK_DUE.search(text) or TRAILING_DUE.search(text)
    ):
        return label(
            f"{ACTION_INFINITIVES[match[1].casefold()]} {match[2].rstrip('. ')}", 150
        )
    return ""


def task_owner(evidence, excerpt, participants):
    # A first-person commitment belongs to the named speaker of this turn.
    if re.search(r"\b(?:je|moi|I)\b", evidence, re.IGNORECASE):
        name, delimiter, _ = excerpt.partition(" : ")
        return name if delimiter and name in participants else ""
    lead = evidence.split(" : ", 1)[-1].casefold()
    return next(
        (name for name in participants if lead.startswith(name.casefold() + " ")), ""
    )
