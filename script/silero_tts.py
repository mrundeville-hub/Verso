#!/usr/bin/env python3
"""Narrate a text file with Silero v5.6 (Russian, offline).

Usage: silero_tts.py <text_file> <output.wav> [speaker]
Speakers: xenia (default), baya, kseniya, aidar, eugene.

Besides the WAV it writes <output>.segments.json: where each piece of text starts and ends in
the audio. Listr uses it to keep the word highlight in step with the voice.
"""
import json
import os
import re
import sys
import textwrap
import wave
from decimal import Decimal

try:
    from num2words import num2words
except ImportError:  # older setups: numbers stay digits, which Silero skips
    num2words = None

# Silero reads no digits at all, so numbers are spelled out first: years and centuries as
# ordinals in the case their noun asks for ("в 1945 году" -> "в тысяча девятьсот сорок
# пятом году"), the rest as plain numbers. ponytail: cardinals stay nominative ("с 5 книгами"
# reads "с пять книгами"); agreeing them with the next word would need a morphology library.
NOUN_CASE = {  # noun form -> (case, plural)
    "год": ("n", False), "года": ("g", False), "году": ("p", False), "годом": ("i", False), "годе": ("p", False),
    "годы": ("n", True), "годов": ("g", True), "годах": ("p", True), "годам": ("d", True),
    "век": ("n", False), "века": ("g", False), "веке": ("p", False), "веку": ("d", False), "веком": ("i", False),
    "веков": ("g", True), "веках": ("p", True), "векам": ("d", True),
}
SHORT_NOUN = {  # abbreviation -> its forms; which one, the preposition before the number decides
    "г.": {"n": "год", "g": "года", "p": "году", "d": "году"}, "гг.": {"n": "годы", "g": "годов", "p": "годах", "d": "годам"},
    "в.": {"n": "век", "g": "века", "p": "веке", "d": "веку"}, "вв.": {"n": "века", "g": "веков", "p": "веках", "d": "векам"},
}
PREPOSITION_CASE = {"в": "p", "во": "p", "о": "p", "об": "p", "на": "p", "при": "p", "к": "d", "ко": "d", "по": "n", "за": "n"}
MONTHS = "января февраля марта апреля мая июня июля августа сентября октября ноября декабря".split()
# ending after a hyphen -> how the ordinal is declined; "й" and "е" also depend on the words around
SUFFIX_FORM = {
    "й": {}, "ый": {}, "ой": {}, "ий": {}, "го": {"case": "g"}, "му": {"case": "d"}, "м": {"case": "p"}, "ом": {"case": "p"},
    "х": {"case": "p", "plural": True}, "ых": {"case": "p", "plural": True}, "ые": {"plural": True}, "ми": {"case": "i", "plural": True},
    "я": {"gender": "f"}, "ая": {"gender": "f"}, "ю": {"case": "a", "gender": "f"}, "ую": {"case": "a", "gender": "f"},
    "е": {"gender": "n"}, "ое": {"gender": "n"},
}
# Ends in a vowel like "армии", but is not what "5-й" belongs to: "5-й или 6-й"
NOT_A_NOUN = "или если после когда где это его она они оно уже еще ещё".split()
ROMAN = {"I": 1, "V": 5, "X": 10, "L": 50, "C": 100}


def roman(value):
    total = 0
    for a, b in zip(value, value[1:] + " "):
        total += -ROMAN[a] if ROMAN.get(b, 0) > ROMAN[a] else ROMAN[a]
    return total


def ordinal(number, case="n", plural=False, **form):
    return num2words(number, lang="ru", to="ordinal", case=case, plural=plural, **form)


def spell_numbers(text):
    if num2words is None:
        return text
    nouns = "|".join(re.escape(noun) for noun in sorted([*NOUN_CASE, *SHORT_NOUN], key=len, reverse=True))
    number = r"(\d{1,4}|[IVXLC]+)"
    suffix = r"(?:\s*-\s*(?:[а-я]{1,2}))?"

    def preposition(m):
        word = re.search(r"(?<![\w-])([а-я]+)\s*$", m.string[:m.start()], re.I)
        return word.group(1).lower() if word else ""

    def dated(m):
        noun = m.group(3)
        if noun in SHORT_NOUN:
            # "в 1812 г." -> "году", "в мае 1812 г.", "с 1812 г." -> "года"
            decade = re.search(r"\d\s*-\s*([а-я]+)\s*гг\.$", m.group())  # "1920-е гг.", "1970-х гг."
            case = "n" if decade and decade.group(1) == "е" else PREPOSITION_CASE.get(preposition(m), "g")
            noun, plural = SHORT_NOUN[noun][case], decade is not None
        else:
            case, plural = NOUN_CASE[noun]
            if case == "p" and not plural and preposition(m) in ("к", "по"):
                case = "d"  # "к 1945 году"
        values = [roman(v) if v.isalpha() else int(v) for v in (m.group(1), m.group(2)) if v]
        words = " — ".join(ordinal(v, case, plural and len(values) == 1) for v in values)
        return f"{words} {noun}"

    def grams(m):
        # Round and with a noun in the genitive after it, "100 г. масла"; a year is "в 400 г. армия".
        value = int(m.group(1))
        if value % 5 or preposition(m) in (*PREPOSITION_CASE, "с", "со", "до", "от", "около", "после"):
            return m.group()
        return f"{value} граммов"

    def day_of_month(m):
        case = {"к": "d", "на": "n", "по": "n", "за": "n"}.get(preposition(m), "g")
        return f"{ordinal(int(m.group(1)), case, gender='n')} {m.group(2)}"

    def percent(m):
        value = m.group(1)
        last = 2 if re.search(r"[.,]", value) else 5 if 10 < int(value) % 100 < 20 else int(value) % 10
        return value + (" процент" if last == 1 else " процента" if 1 < last < 5 else " процентов")

    def cardinal(m):
        digits = re.sub(r"\D", "", m.group())
        # Past the billions it is a code or a phone number: read digit by digit.
        return num2words(int(digits), lang="ru") if len(digits) <= 12 else " ".join(num2words(int(d), lang="ru") for d in digits)

    def decimal(m):
        # Not a float: 0.00005 would turn into "5e-05".
        return num2words(Decimal(f"{m.group(1)}.{m.group(2).rstrip('0') or '0'}"), lang="ru")

    def full_date(m):
        day, month, year = int(m.group(1)), int(m.group(2)), int(m.group(3))
        if not (1 <= day <= 31 and 1 <= month <= 12):
            return m.group()
        return f"{ordinal(day, 'g')} {MONTHS[month - 1]} {ordinal(year, 'g')} года"

    def suffixed(m):
        value, ending = int(m.group(1)), m.group(2) or m.group(3)
        form = SUFFIX_FORM[ending]
        following = re.match(r"\s+([а-яё]{3,})", m.string[m.end():], re.I)
        following = following.group(1).lower() if following else ""
        if ending in ("й", "ой") and following not in NOT_A_NOUN and re.search(r"[аеиоуыюя]$", following):
            form = {"case": "g", "gender": "f"}  # "в 5-й армии", but "5-й этаж"
        elif ending == "е" and value % 10 == 0 and (value >= 100 or following.startswith("год")):
            form = {"plural": True}  # "в 1970-е", "90-е годы", but "3-е место"
        return ordinal(value, **form)

    # "22.06.1941"
    text = re.sub(r"(?<![\d.])(?:(\d{1,2})\.(\d{1,2})\.(\d{4}))(?!\.?\d)(?:\s*г(?:\.|ода)(?![а-я]))?", full_date, text)
    text = re.sub(r"(?<![\d.,–—-])(\d{1,3})\s*г\.(?=\s+[а-яё]{3,}[аяиы](?![а-яё]))", grams, text)
    # "1945 году", "1941–1945 годах", "XIX век", "1990-х годов"
    text = re.sub(rf"(?<!\d[.,])\b(?:{number}{suffix}\s*[-–—]\s*)?{number}{suffix}\s*({nouns})(?![а-я])",
                  dated, text)
    text = re.sub(rf"(?<![\d.,])\b(\d{{1,2}})\s+({'|'.join(MONTHS)})(?![а-яё])", day_of_month, text)
    text = re.sub(r"(\d+(?:[.,]\d+)?)\s*%", percent, text)
    # "1990-х", "5-й", "21-го"; the one-letter endings only right after the hyphen: "в 1945 - я родился"
    text = re.sub(r"\b(\d{1,9})(?:\s*-\s*(ый|ой|ий|й|го|му|м|х)|-(ая|ое|ые|ую|ых|ом|ми|я|е|ю))(?![а-яё])", suffixed, text)
    text = re.sub(r"\b(\d{1,3}(?:[ \u00a0\u202f]\d{3})+)\b", lambda m: re.sub(r"\D", "", m.group()), text)  # "10 000"
    text = re.sub(r"(?<![\d.,])(\d{1,9})[.,](\d{1,6})(?![.,]?\d)", decimal, text)
    return re.sub(r"\d+", cardinal, text)


if sys.argv[1:] == ["--check"]:
    for source, expected in [
        ("в 1945 году", "в тысяча девятьсот сорок пятом году"),
        ("к 1945 году", "к тысяча девятьсот сорок пятому году"),
        ("весна 1945 года", "весна тысяча девятьсот сорок пятого года"),
        ("в 1941–1945 годах", "в тысяча девятьсот сорок первом — тысяча девятьсот сорок пятом годах"),
        ("в 1990-х годах", "в тысяча девятьсот девяностых годах"),
        ("в XIX веке", "в девятнадцатом веке"),
        ("в 1812 г.", "в тысяча восемьсот двенадцатом году"),
        ("21-го числа", "двадцать первого числа"),
        ("ему 42, а ей 3,5", "ему сорок два, а ей три целых пять десятых"),
        ("10 000 книг", "десять тысяч книг"),
        ("в 1970-х гг., 1920-е гг.", "в тысяча девятьсот семидесятых годах, тысяча девятьсот двадцатые годы"),
        ("21% и 4,5 %, 11%", "двадцать один процент и четыре целых пять десятых процента, одиннадцать процентов"),
        ("к 5 мая", "к пятому мая"),
        ("264 422 237 156 012", "два шесть четыре четыре два два два три семь один пять шесть ноль один два"),
        ("5 сентября 2011 г. и", "пятого сентября две тысячи одиннадцатого года и"),
        ("с 1914 г. по 1918 г.", "с тысяча девятьсот четырнадцатого года по тысяча девятьсот восемнадцатый год"),
        ("экономист XIX в., в XX в.", "экономист девятнадцатого века, в двадцатом веке"),
        ("в 1941–1945 гг.", "в тысяча девятьсот сорок первом — тысяча девятьсот сорок пятом годах"),
        ("100 г. масла", "сто граммов масла"),
        ("Добавить 100 г. масла", "Добавить сто граммов масла"),
        ("5-й или 6-й", "пятый или шестой"),
        ("17 000,5 и 0,00005", "семнадцать тысяч целых пять десятых и ноль целых пять стотысячных"),
        ("в 400 г. армия", "в четырёхсотом году армия"),
        ("22.06.1941", "двадцать второго июня тысяча девятьсот сорок первого года"),
        ("1-я армия, 2-е издание", "первая армия, второе издание"),
        ("в 1-й армии, 5-й этаж", "в первой армии, пятый этаж"),
        ("в 1970-е, 90-е годы", "в тысяча девятьсот семидесятые, девяностые годы"),
        ("в 1945 - я родился", "в одна тысяча девятьсот сорок пять - я родился"),
        ("раздел 1.2.3", "раздел один.два.три"),
    ]:
        assert spell_numbers(source) == expected, (source, spell_numbers(source))
    print("ok")
    sys.exit(0)

import numpy as np
import silero
import torch

text_path, out_path = (os.path.abspath(path) for path in sys.argv[1:3])
speaker = sys.argv[3] if len(sys.argv) > 3 else "xenia"
rate = 48000

text = open(text_path, encoding="utf-8").read()
# Loaded by its file, not through silero_tts(): that one fetches a list of models from the network
# first, so an "offline" voice failed without it. The first run downloads the model (148 MB).
MODEL = "v5_6_ru.pt"
model_path = os.path.join(os.path.dirname(silero.__file__), "model", MODEL)
if not os.path.isfile(model_path):
    os.makedirs(os.path.dirname(model_path), exist_ok=True)
    torch.hub.download_url_to_file(f"https://models.silero.ai/models/tts/ru/{MODEL}", model_path, progress=False)
model = torch.package.PackageImporter(model_path).load_pickle("tts_models", "model")

# Same splitting as Listr's Piper runner: sentence ends after 30+ characters, commas and
# dashes after 90+, and at the end of every paragraph. Silero also refuses very long inputs, so short pieces are required here.
spans, start = [], None
for match in re.finditer(r'.+?(?:[.!?…,;:—–]+["»”)\]]*(?:\s+|$)|\n|$)', text, re.S):
    if start is None:
        start = match.start()
    length = match.end() - start
    strong = re.search(r'[.!?…]["»”)\]]*\s*$', match.group()) is not None
    if length >= 90 or (strong and length >= 30) or match.group().endswith("\n"):
        spans.append((start, match.end()))
        start = None
if start is not None:
    spans.append((start, len(text)))


def utf16(value):
    return len(value.encode("utf-16-le")) // 2


segments, frames, offset, previous = [], 0, 0, 0
with wave.open(out_path, "wb") as wav:
    wav.setnchannels(1)
    wav.setsampwidth(2)
    wav.setframerate(rate)
    for a, b in spans:
        offset += utf16(text[previous:a])
        previous = a
        spoken = []
        # Past about 1,000 characters Silero gives up: a run without punctuation goes in parts.
        # "**" and "^" are its own markup for stress: in a book they are footnote marks.
        for part in textwrap.wrap(re.sub(r"\*{2,}|\^", " ", spell_numbers(text[a:b])), 800):
            if not re.search(r"[а-я]", part, re.I):  # "ё" alone does not count: it cannot say it
                continue  # it knows only Russian letters: "* * *" and foreign words are passed over
            try:
                spoken.append(model.apply_tts(text=part, speaker=speaker, sample_rate=rate).numpy())
            except Exception as error:  # a failed chapter can be tried again; one with a hole would pass for whole
                sys.exit(f"Silero could not read “{part[:80]}”: {error}")
        if not spoken:
            continue
        samples = (np.concatenate(spoken) * 32767).clip(-32768, 32767).astype(np.int16)
        wav.writeframes(samples.tobytes())
        segments.append({
            "location": offset, "length": utf16(text[a:b]),
            "start": frames / rate, "end": (frames + len(samples)) / rate,
        })
        frames += len(samples)

if not frames:
    sys.exit("Silero produced no audio for this text.")

with open(out_path + ".segments.json", "w") as handle:
    json.dump(segments, handle)
