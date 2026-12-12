"""Build offline country labels at Duskey's saved coordinate precision.

Download https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/ne_50m_admin_0_countries.geojson
(public domain, https://www.naturalearthdata.com/about/terms-of-use/) and pass its path as the argument.
No network access or third-party packages needed to build or run Duskey.
"""
import hashlib
import json
import math
import sys
from collections import defaultdict
from pathlib import Path


def add_polygon(rows, polygon, code):
    # Intersect each latitude with the outline and holes using even-odd fill.
    crossings = defaultdict(list)
    for ring in polygon:
        for (x, y), (u, v) in zip(ring, ring[1:]):
            for lat in range(math.ceil(min(y, v) * 10), math.ceil(max(y, v) * 10)):
                lon = x + (lat / 10 - y) * (u - x) / (v - y)
                crossings[lat].append(math.ceil(lon * 10))
    for lat, points in crossings.items():
        points.sort()
        assert len(points) % 2 == 0
        for left, right in zip(points[::2], points[1::2]):
            if left < right:
                rows[lat].append((left, right, code))


def main():
    source = Path(sys.argv[1]).read_bytes()
    if hashlib.sha256(source).hexdigest() != "3e458fc036ad0a66411f2c1e6cac49c5d7bfb81cb1123bc513b22511a2b7fdeb":
        raise ValueError("Expected Natural Earth 50m countries from v5.1.2")
    rows = defaultdict(list)
    for feature in json.loads(source)["features"]:
        code = feature["properties"]["ISO_A2_EH"]
        if len(code) != 2:
            continue
        geometry = feature["geometry"]
        polygons = geometry["coordinates"]
        if geometry["type"] == "Polygon":
            polygons = [polygons]
        for polygon in polygons:
            add_polygon(rows, polygon, code)
    destination = Path(__file__).resolve().parents[1] / "Duskey/Core/CountryRows.txt"
    with destination.open("w", encoding="ascii") as output:
        print("# Latitude and longitude spans in tenths of a degree. Natural Earth 50m v5.1.2.", file=output)
        for lat in sorted(rows):
            print(lat, *(f"{a},{b},{code}" for a, b, code in sorted(rows[lat])), file=output)


if __name__ == "__main__":
    main()
