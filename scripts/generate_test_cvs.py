#!/usr/bin/env python3
"""Generates fictitious test CVs from their ground truth.

For each entry of tests/fixtures/generator/layouts.json, the expected JSON
(tests/fixtures/expected/<name>.json, the single source of truth) is laid out as HTML
(tests/fixtures/cvs/src/<name>.html) and printed to PDF (tests/fixtures/cvs/<name>.pdf) with Chrome.
Ground truth is right by construction: every value of the PDF comes from the JSON
(raw values such as period_raw or level_raw are printed verbatim).

Usage:
    scripts/generate_test_cvs.py              # all generated CVs
    scripts/generate_test_cvs.py cv_07_...    # only some
"""
import html
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "tests" / "fixtures"
CHROME = os.environ.get("CHROME", "google-chrome")

LABELS = {
    "fr": dict(profile="Profil", experience="Expérience professionnelle", education="Formation",
               skills="Compétences", languages="Langues", certifications="Certifications", projects="Projets",
               interests="Centres d'intérêt", contact="Contact", tech="Technologies", born="Date de naissance",
               born_year="Année de naissance", period="Période", position="Poste", company="Entreprise",
               contract="Contrat", in_=" ", sep=" : "),
    "en": dict(profile="Profile", experience="Work experience", education="Education", skills="Skills",
               languages="Languages", certifications="Certifications", projects="Projects", interests="Interests",
               contact="Contact", tech="Technologies", born="Date of birth", born_year="Year of birth",
               period="Period", position="Position", company="Company", contract="Contract", in_=" in ", sep=": "),
}
MONTHS = {
    "fr": ["Janvier", "Février", "Mars", "Avril", "Mai", "Juin", "Juillet", "Août", "Septembre", "Octobre",
           "Novembre", "Décembre"],
    "en": ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
           "November", "December"],
}


def e(text):
    return html.escape(text or "")


def fmt_date(value, lang):
    """Partial date → printed text with exactly the same precision."""
    if not value:
        return None
    parts = value.split("-")
    if len(parts) == 1:
        return parts[0]
    if len(parts) == 2:
        return f"{MONTHS[lang][int(parts[1]) - 1]} {parts[0]}"
    return f"{parts[2]}/{parts[1]}/{parts[0]}"


def join(items, sep=" · "):
    return sep.join(i for i in items if i)


class Cv:
    def __init__(self, data, lang):
        self.d, self.lang, self.L = data, lang, LABELS[lang]
        self.c = data["candidate"]

    # --- small blocks -----------------------------------------------------------------
    def name(self):
        return f"<h1>{e(self.c['first_name'])} {e(self.c['last_name'])}</h1>" \
               f"<div class='headline'>{e(self.c['headline'])}</div>"

    def location(self):
        loc = self.c["location"]
        return join([loc["city"], loc["country"]], ", ") or None

    def contact_items(self):
        c, L = self.c, self.L
        born = None
        if c["birth_date"]:
            label = L["born_year"] if len(c["birth_date"]) == 4 else L["born"]
            born = f"{label}{L['sep']}{fmt_date(c['birth_date'], self.lang)}"
        return [x for x in [self.location(), c["email"], c["phone"], c["linkedin_url"], c["github_url"],
                            c["website_url"], born] if x]

    def section(self, key, body, cls=""):
        return f"<section class='{cls}'><h2>{e(self.L[key])}</h2>{body}</section>" if body else ""

    def summary(self):
        return self.section("profile", f"<p>{e(self.c['summary'])}</p>" if self.c["summary"] else "")

    def edu_title(self, x):
        title = join([x["degree"], x["field_of_study"]], self.L["in_"])
        return join([title, x["institution"]], " — ")

    def experience_items(self):
        out = []
        for x in self.d["experiences"]:
            meta = join([x["employment_type_raw"], x["location"]["city"], x["period_raw"]])
            tech = f"<div class='meta'>{e(self.L['tech'])}{self.L['sep']}{e(', '.join(x['technologies']))}</div>" \
                if x["technologies"] else ""
            desc = f"<p>{e(x['description'])}</p>" if x["description"] else ""
            out.append(f"<div class='item'><div class='t'>{e(join([x['job_title'], x['company']], ' — '))}</div>"
                       f"<div class='meta'>{e(meta)}</div>{desc}{tech}</div>")
        return "".join(out)

    def education_items(self):
        return "".join(f"<div class='item'><div class='t'>{e(self.edu_title(x))}</div>"
                       f"<div class='meta'>{e(x['period_raw'])}</div></div>" for x in self.d["educations"])

    def skills(self, as_list=False):
        names = [s["name"] for s in self.d["skills"]]
        if not names:
            return ""
        body = "<ul>" + "".join(f"<li>{e(n)}</li>" for n in names) + "</ul>" if as_list \
            else f"<p>{e(', '.join(names))}</p>"
        return self.section("skills", body)

    def languages(self, as_list=True):
        items = [join([x["name"], x["level_raw"]], self.L["sep"]) for x in self.d["languages"]]
        if not items:
            return ""
        body = "<ul>" + "".join(f"<li>{e(i)}</li>" for i in items) + "</ul>" if as_list \
            else f"<p>{e(' · '.join(items))}</p>"
        return self.section("languages", body)

    def certifications(self):
        items = [join([x["name"], x["issuer"], fmt_date(x["issued_date"], self.lang)], " — ")
                 for x in self.d["certifications"]]
        return self.section("certifications", "".join(f"<p>{e(i)}</p>" for i in items))

    def projects(self):
        out = []
        for x in self.d["projects"]:
            meta = join([f"{self.L['tech']}{self.L['sep']}{', '.join(x['technologies'])}" if x["technologies"] else None,
                         x["url"]])
            out.append(f"<div class='item'><div class='t'>{e(x['name'])}</div><p>{e(x['description'])}</p>"
                       f"<div class='meta'>{e(meta)}</div></div>")
        return self.section("projects", "".join(out))

    def interests(self, as_list=False):
        if not self.d["interests"]:
            return ""
        body = "<ul>" + "".join(f"<li>{e(i)}</li>" for i in self.d["interests"]) + "</ul>" if as_list \
            else f"<p>{e(', '.join(self.d['interests']))}</p>"
        return self.section("interests", body)

    # --- layouts ------------------------------------------------------------------------
    def single(self, extra_class=""):
        return (f"<div class='single {extra_class}'>{self.name()}"
                f"<div class='contact'>{e(' · '.join(self.contact_items()))}</div>"
                f"{self.summary()}{self.section('experience', self.experience_items())}"
                f"{self.section('education', self.education_items(), 'edu')}"
                f"{self.skills()}{self.languages()}{self.certifications()}{self.projects()}{self.interests()}</div>")

    def two_pages(self):
        return self.single("roomy")

    def sidebar(self, side):
        contact = self.section("contact", "".join(f"<p>{e(i)}</p>" for i in self.contact_items()))
        aside = f"<aside>{contact}{self.skills(as_list=True)}{self.languages()}{self.interests(as_list=True)}</aside>"
        main = (f"<main>{self.name()}{self.summary()}{self.section('experience', self.experience_items())}"
                f"{self.section('education', self.education_items())}{self.certifications()}{self.projects()}</main>")
        return f"<div class='page {side}'>{aside + main if side == 'left' else main + aside}</div>"

    def sidebar_left(self):
        return self.sidebar("left")

    def sidebar_right(self):
        return self.sidebar("right")

    def table(self):
        L = self.L
        rows = []
        for x in self.d["experiences"]:
            rows.append(f"<tr><td>{e(x['period_raw'])}</td><td>{e(x['job_title'])}</td><td>{e(x['company'])}</td>"
                        f"<td>{e(x['employment_type_raw'])}</td></tr>")
            details = join([x["description"],
                            f"{L['tech']}{L['sep']}{', '.join(x['technologies'])}" if x["technologies"] else None], " ")
            if details:
                rows.append(f"<tr class='details'><td></td><td colspan='3'>{e(details)}</td></tr>")
        table = (f"<table><thead><tr><th>{L['period']}</th><th>{L['position']}</th><th>{L['company']}</th>"
                 f"<th>{L['contract']}</th></tr></thead><tbody>{''.join(rows)}</tbody></table>")
        return (f"<div class='single'>{self.name()}<div class='contact'>{e(' · '.join(self.contact_items()))}</div>"
                f"{self.summary()}{self.section('experience', table)}"
                f"{self.section('education', self.education_items())}{self.skills()}{self.languages()}"
                f"{self.certifications()}{self.projects()}{self.interests()}</div>")

    def compact(self):
        L = self.L
        exp = "".join(
            f"<p><b>{e(x['period_raw'])}</b> · {e(join([x['job_title'], x['company']], ', '))}"
            f"{' (' + e(x['employment_type_raw']) + ')' if x['employment_type_raw'] else ''}"
            f"{' — ' + e(x['description']) if x['description'] else ''}"
            f"{' ' + e(L['tech']) + e(L['sep']) + e(', '.join(x['technologies'])) + '.' if x['technologies'] else ''}</p>"
            for x in self.d["experiences"])
        edu = "".join(f"<p><b>{e(x['period_raw'])}</b> · {e(self.edu_title(x))}</p>" for x in self.d["educations"])
        return (f"<div class='single compact'>{self.name()}<div class='contact'>{e(' · '.join(self.contact_items()))}</div>"
                f"{self.summary()}{self.section('experience', exp)}{self.section('education', edu)}"
                f"{self.skills()}{self.languages(as_list=False)}{self.certifications()}{self.projects()}"
                f"{self.interests()}</div>")


CSS = """
@page { size: A4; margin: 0; }
body { margin: 0; font-family: "DejaVu Sans", Arial, sans-serif; font-size: 10pt; color: #222; line-height: 1.4; }
h1 { font-size: 20pt; margin: 0; } .headline { font-size: 12pt; color: #555; margin: 2px 0 8px; }
h2 { font-size: 11.5pt; text-transform: uppercase; border-bottom: 1px solid #999; margin: 14px 0 6px; }
p { margin: 2px 0 4px; } ul { margin: 0; padding-left: 16px; }
.item { margin-bottom: 8px; } .t { font-weight: bold; } .meta { color: #555; font-size: 9pt; }
.contact { font-size: 9pt; color: #444; }
.single { padding: 16mm 18mm; }
.roomy { font-size: 12pt; line-height: 1.9; } .roomy .item { margin-bottom: 18px; } .roomy .edu { break-before: page; }
.compact { font-size: 9pt; line-height: 1.25; padding: 10mm 12mm; } .compact h2 { margin: 6px 0 2px; font-size: 10pt; }
.page { display: grid; min-height: 297mm; } .page.left { grid-template-columns: 65mm 1fr; }
.page.right { grid-template-columns: 1fr 65mm; }
aside { background: #2d4a3e; color: #fff; padding: 14mm 7mm; font-size: 9pt; } aside h2 { border-color: #9bb; }
main { padding: 14mm 11mm; }
table { border-collapse: collapse; width: 100%; font-size: 9pt; }
th, td { border: 1px solid #bbb; padding: 4px 6px; text-align: left; vertical-align: top; }
th { background: #eee; } tr.details td { border-top: none; color: #333; }
"""


def build(name, spec):
    data = json.loads((FIXTURES / "expected" / f"{name}.json").read_text())
    body = getattr(Cv(data, spec["lang"]), spec["layout"])()
    page = (f"<!doctype html>\n<html lang='{spec['lang']}'>\n<head>\n<meta charset='utf-8'>\n"
            f"<title>CV fictif — {e(data['candidate']['first_name'])} {e(data['candidate']['last_name'])}</title>\n"
            f"<!-- GENERATED by scripts/generate_test_cvs.py from tests/fixtures/expected/{name}.json "
            f"(layout {spec['layout']}, {spec['lang']}). Do not edit. -->\n"
            f"<style>{CSS}</style>\n</head>\n<body>{body}</body>\n</html>\n")
    src = FIXTURES / "cvs" / "src" / f"{name}.html"
    src.write_text(page)
    pdf = FIXTURES / "cvs" / f"{name}.pdf"
    subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--no-pdf-header-footer", "--print-to-pdf-no-header",
                    f"--print-to-pdf={pdf}", src.as_uri()], check=True, capture_output=True)
    print(f"generated {pdf.relative_to(ROOT)}  ({spec['layout']}, {spec['lang']})")


def main():
    specs = {k: v for k, v in json.loads((FIXTURES / "generator" / "layouts.json").read_text()).items()
             if not k.startswith("_")}
    names = sys.argv[1:] or list(specs)
    for name in names:
        build(name, specs[name])


if __name__ == "__main__":
    main()
