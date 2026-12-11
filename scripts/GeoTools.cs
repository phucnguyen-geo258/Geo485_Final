// ------------------------------------------------------------
// GeoTools: small geometry helper used by 02_process_data.ps1.
// Compiled in memory by PowerShell (Add-Type); nothing is installed.
//
// All lengths and areas are measured in a projected CRS:
// NAD83 / UTM zone 10N (EPSG:26910; GRS 1980 ellipsoid, central
// meridian 123 W), which covers the whole study area.
// Input and output geometry is GeoJSON longitude/latitude (EPSG:4326).
// ------------------------------------------------------------
using System;
using System.Collections;
using System.Collections.Generic;

public class PolygonSet
{
    // Each ring is stored projected (meters). Rings of a polygon: first = outer, others = holes.
    public List<double[]> Xs = new List<double[]>();
    public List<double[]> Ys = new List<double[]>();
    public List<double[]> Lon = new List<double[]>();
    public List<double[]> Lat = new List<double[]>();
    public List<bool> IsHole = new List<bool>();
    public double MinX = double.MaxValue, MinY = double.MaxValue, MaxX = double.MinValue, MaxY = double.MinValue;
}

public class LineSet
{
    public List<double[]> Xs = new List<double[]>();
    public List<double[]> Ys = new List<double[]>();
}

public static class GeoTools
{
    // ---------- Projection: longitude/latitude to UTM zone 10N (meters) ----------
    public static void ToUtm10(double lon, double lat, out double x, out double y)
    {
        const double a = 6378137.0, f = 1 / 298.257222101, k0 = 0.9996; // GRS 1980 (NAD83)
        double lon0 = -123.0 * Math.PI / 180.0;
        double e2 = f * (2 - f), ep2 = e2 / (1 - e2);
        double phi = lat * Math.PI / 180.0, lam = lon * Math.PI / 180.0;
        double sinPhi = Math.Sin(phi), cosPhi = Math.Cos(phi), tanPhi = Math.Tan(phi);
        double N = a / Math.Sqrt(1 - e2 * sinPhi * sinPhi);
        double T = tanPhi * tanPhi, C = ep2 * cosPhi * cosPhi, A = (lam - lon0) * cosPhi;
        double e4 = e2 * e2, e6 = e4 * e2;
        double M = a * ((1 - e2 / 4 - 3 * e4 / 64 - 5 * e6 / 256) * phi
                 - (3 * e2 / 8 + 3 * e4 / 32 + 45 * e6 / 1024) * Math.Sin(2 * phi)
                 + (15 * e4 / 256 + 45 * e6 / 1024) * Math.Sin(4 * phi)
                 - (35 * e6 / 3072) * Math.Sin(6 * phi));
        x = k0 * N * (A + (1 - T + C) * Math.Pow(A, 3) / 6 + (5 - 18 * T + T * T + 72 * C - 58 * ep2) * Math.Pow(A, 5) / 120) + 500000.0;
        y = k0 * (M + N * tanPhi * (A * A / 2 + (5 - T + 9 * C + 4 * C * C) * Math.Pow(A, 4) / 24
                 + (61 - 58 * T + T * T + 600 * C - 330 * ep2) * Math.Pow(A, 6) / 720));
    }

    public static double[] Project(double lon, double lat)
    {
        double x, y; ToUtm10(lon, lat, out x, out y); return new double[] { x, y };
    }

    public static double HaversineKm(double lon1, double lat1, double lon2, double lat2)
    {
        double r = 6371.0088, p1 = lat1 * Math.PI / 180, p2 = lat2 * Math.PI / 180;
        double dp = p2 - p1, dl = (lon2 - lon1) * Math.PI / 180;
        double h = Math.Sin(dp / 2) * Math.Sin(dp / 2) + Math.Cos(p1) * Math.Cos(p2) * Math.Sin(dl / 2) * Math.Sin(dl / 2);
        return 2 * r * Math.Asin(Math.Sqrt(h));
    }

    // ---------- Parsing GeoJSON coordinates (nested arrays from PowerShell) ----------
    static List<object> AsList(object o)
    {
        var list = new List<object>();
        foreach (object item in (IEnumerable)o) list.Add(item);
        return list;
    }

    static double D(object o) { return Convert.ToDouble(o); }

    static void AddRing(PolygonSet set, object ringObject, bool hole)
    {
        var pts = AsList(ringObject);
        int n = pts.Count;
        var xs = new double[n]; var ys = new double[n]; var lo = new double[n]; var la = new double[n];
        for (int i = 0; i < n; i++)
        {
            var p = AsList(pts[i]);
            lo[i] = D(p[0]); la[i] = D(p[1]);
            ToUtm10(lo[i], la[i], out xs[i], out ys[i]);
            if (xs[i] < set.MinX) set.MinX = xs[i]; if (xs[i] > set.MaxX) set.MaxX = xs[i];
            if (ys[i] < set.MinY) set.MinY = ys[i]; if (ys[i] > set.MaxY) set.MaxY = ys[i];
        }
        set.Xs.Add(xs); set.Ys.Add(ys); set.Lon.Add(lo); set.Lat.Add(la); set.IsHole.Add(hole);
    }

    public static PolygonSet ParsePolygon(string type, object coordinates)
    {
        var set = new PolygonSet();
        if (type == "Polygon")
        {
            var rings = AsList(coordinates);
            for (int r = 0; r < rings.Count; r++) AddRing(set, rings[r], r > 0);
        }
        else if (type == "MultiPolygon")
        {
            foreach (object polygon in AsList(coordinates))
            {
                var rings = AsList(polygon);
                for (int r = 0; r < rings.Count; r++) AddRing(set, rings[r], r > 0);
            }
        }
        else throw new ArgumentException("Not a polygon: " + type);
        return set;
    }

    public static LineSet ParseLines(string type, object coordinates)
    {
        var set = new LineSet();
        var parts = new List<object>();
        if (type == "LineString") parts.Add(coordinates);
        else if (type == "MultiLineString") parts = AsList(coordinates);
        else throw new ArgumentException("Not a line: " + type);
        foreach (object part in parts)
        {
            var pts = AsList(part);
            var xs = new double[pts.Count]; var ys = new double[pts.Count];
            for (int i = 0; i < pts.Count; i++)
            {
                var p = AsList(pts[i]);
                ToUtm10(D(p[0]), D(p[1]), out xs[i], out ys[i]);
            }
            set.Xs.Add(xs); set.Ys.Add(ys);
        }
        return set;
    }

    // ---------- Polygon measurements ----------
    static double RingArea(double[] xs, double[] ys)
    {
        double s = 0; int n = xs.Length;
        for (int i = 0, j = n - 1; i < n; j = i++) s += (xs[j] * ys[i]) - (xs[i] * ys[j]);
        return Math.Abs(s) / 2.0;
    }

    // Area in square meters (outer rings minus holes).
    public static double AreaM2(PolygonSet poly)
    {
        double total = 0;
        for (int r = 0; r < poly.Xs.Count; r++)
        {
            double a = RingArea(poly.Xs[r], poly.Ys[r]);
            total += poly.IsHole[r] ? -a : a;
        }
        return total;
    }

    public static bool ContainsProjected(PolygonSet poly, double x, double y)
    {
        if (x < poly.MinX || x > poly.MaxX || y < poly.MinY || y > poly.MaxY) return false;
        bool inside = false;
        for (int r = 0; r < poly.Xs.Count; r++)
        {
            var xs = poly.Xs[r]; var ys = poly.Ys[r];
            for (int i = 0, j = xs.Length - 1; i < xs.Length; j = i++)
            {
                if (((ys[i] > y) != (ys[j] > y)) && (x < (xs[j] - xs[i]) * (y - ys[i]) / (ys[j] - ys[i]) + xs[i])) inside = !inside;
            }
        }
        return inside;
    }

    public static bool Contains(PolygonSet poly, double lon, double lat)
    {
        double x, y; ToUtm10(lon, lat, out x, out y);
        return ContainsProjected(poly, x, y);
    }

    // Area-weighted centroid (longitude, latitude), using the largest outer ring.
    public static double[] Centroid(PolygonSet poly)
    {
        double best = -1; double[] result = null;
        for (int r = 0; r < poly.Lon.Count; r++)
        {
            if (poly.IsHole[r]) continue;
            var xs = poly.Lon[r]; var ys = poly.Lat[r];
            double a = 0, cx = 0, cy = 0;
            for (int i = 0, j = xs.Length - 1; i < xs.Length; j = i++)
            {
                double cross = xs[j] * ys[i] - xs[i] * ys[j];
                a += cross; cx += (xs[j] + xs[i]) * cross; cy += (ys[j] + ys[i]) * cross;
            }
            a /= 2; if (Math.Abs(a) > best) { best = Math.Abs(a); result = new double[] { cx / (6 * a), cy / (6 * a) }; }
        }
        return result;
    }

    // Intersection area of two polygon sets by grid sampling (cell size in meters).
    public static double IntersectAreaM2(PolygonSet a, PolygonSet b, double cell)
    {
        double x0 = Math.Max(a.MinX, b.MinX), x1 = Math.Min(a.MaxX, b.MaxX);
        double y0 = Math.Max(a.MinY, b.MinY), y1 = Math.Min(a.MaxY, b.MaxY);
        if (x0 >= x1 || y0 >= y1) return 0;
        long count = 0;
        for (double x = x0 + cell / 2; x < x1; x += cell)
            for (double y = y0 + cell / 2; y < y1; y += cell)
                if (ContainsProjected(a, x, y) && ContainsProjected(b, x, y)) count++;
        return count * cell * cell;
    }

    // ---------- Line measurements ----------
    public static double Length(LineSet lines)
    {
        double total = 0;
        for (int k = 0; k < lines.Xs.Count; k++)
        {
            var xs = lines.Xs[k]; var ys = lines.Ys[k];
            for (int i = 1; i < xs.Length; i++) total += Math.Sqrt((xs[i] - xs[i - 1]) * (xs[i] - xs[i - 1]) + (ys[i] - ys[i - 1]) * (ys[i] - ys[i - 1]));
        }
        return total;
    }

    // Length (meters) of the parts of the lines that fall inside the polygon set.
    public static double LengthInside(LineSet lines, PolygonSet poly)
    {
        double total = 0;
        var ts = new List<double>();
        for (int k = 0; k < lines.Xs.Count; k++)
        {
            var lx = lines.Xs[k]; var ly = lines.Ys[k];
            for (int s = 1; s < lx.Length; s++)
            {
                double px = lx[s - 1], py = ly[s - 1], qx = lx[s], qy = ly[s];
                if (Math.Max(px, qx) < poly.MinX || Math.Min(px, qx) > poly.MaxX || Math.Max(py, qy) < poly.MinY || Math.Min(py, qy) > poly.MaxY) continue;
                double dx = qx - px, dy = qy - py, segLen = Math.Sqrt(dx * dx + dy * dy);
                if (segLen == 0) continue;
                ts.Clear(); ts.Add(0); ts.Add(1);
                double sx0 = Math.Min(px, qx), sx1 = Math.Max(px, qx), sy0 = Math.Min(py, qy), sy1 = Math.Max(py, qy);
                for (int r = 0; r < poly.Xs.Count; r++)
                {
                    var rx = poly.Xs[r]; var ry = poly.Ys[r];
                    for (int i = 1; i < rx.Length; i++)
                    {
                        double ax = rx[i - 1], ay = ry[i - 1], bx = rx[i], by = ry[i];
                        if (Math.Max(ax, bx) < sx0 || Math.Min(ax, bx) > sx1 || Math.Max(ay, by) < sy0 || Math.Min(ay, by) > sy1) continue;
                        double ex = bx - ax, ey = by - ay;
                        double denom = dx * ey - dy * ex;
                        if (denom == 0) continue;
                        double t = ((ax - px) * ey - (ay - py) * ex) / denom;
                        double u = ((ax - px) * dy - (ay - py) * dx) / denom;
                        if (t > 0 && t < 1 && u >= 0 && u <= 1) ts.Add(t);
                    }
                }
                ts.Sort();
                for (int i = 1; i < ts.Count; i++)
                {
                    if (ts[i] - ts[i - 1] <= 0) continue;
                    double mid = (ts[i] + ts[i - 1]) / 2;
                    if (ContainsProjected(poly, px + dx * mid, py + dy * mid)) total += (ts[i] - ts[i - 1]) * segLen;
                }
            }
        }
        return total;
    }

    // Shortest straight-line distance (meters) from a lon/lat point to any line.
    public static double NearestDistanceM(LineSet lines, double lon, double lat)
    {
        double x, y; ToUtm10(lon, lat, out x, out y);
        double best = double.MaxValue;
        for (int k = 0; k < lines.Xs.Count; k++)
        {
            var lx = lines.Xs[k]; var ly = lines.Ys[k];
            for (int s = 1; s < lx.Length; s++)
            {
                double ax = lx[s - 1], ay = ly[s - 1], bx = lx[s], by = ly[s];
                double dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy;
                double t = len2 == 0 ? 0 : Math.Max(0, Math.Min(1, ((x - ax) * dx + (y - ay) * dy) / len2));
                double cx = ax + t * dx, cy = ay + t * dy;
                double d = Math.Sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
                if (d < best) best = d;
            }
        }
        return best;
    }

    // ---------- Simplification (Douglas-Peucker) and coordinate rounding ----------
    static void Simplify(double[] xs, double[] ys, int lo, int hi, double tol, bool[] keep)
    {
        if (hi <= lo + 1) return;
        double ax = xs[lo], ay = ys[lo], bx = xs[hi], by = ys[hi];
        double dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy, maxD = -1; int idx = -1;
        for (int i = lo + 1; i < hi; i++)
        {
            double t = len2 == 0 ? 0 : Math.Max(0, Math.Min(1, ((xs[i] - ax) * dx + (ys[i] - ay) * dy) / len2));
            double cx = ax + t * dx, cy = ay + t * dy;
            double d = Math.Sqrt((xs[i] - cx) * (xs[i] - cx) + (ys[i] - cy) * (ys[i] - cy));
            if (d > maxD) { maxD = d; idx = i; }
        }
        if (maxD > tol) { keep[idx] = true; Simplify(xs, ys, lo, idx, tol, keep); Simplify(xs, ys, idx, hi, tol, keep); }
    }

    static object[] SimplifyPath(object pathObject, double tol, int digits, bool closed)
    {
        var pts = AsList(pathObject);
        int n = pts.Count;
        var lon = new double[n]; var lat = new double[n]; var xs = new double[n]; var ys = new double[n];
        for (int i = 0; i < n; i++)
        {
            var p = AsList(pts[i]); lon[i] = D(p[0]); lat[i] = D(p[1]); ToUtm10(lon[i], lat[i], out xs[i], out ys[i]);
        }
        var keep = new bool[n];
        if (n > 0) { keep[0] = true; keep[n - 1] = true; }
        if (closed && n > 8) { int mid = n / 2; keep[mid] = true; Simplify(xs, ys, 0, mid, tol, keep); Simplify(xs, ys, mid, n - 1, tol, keep); }
        else Simplify(xs, ys, 0, n - 1, tol, keep);
        var result = new List<object>();
        object[] last = null;
        for (int i = 0; i < n; i++)
        {
            if (!keep[i]) continue;
            var pt = new object[] { Math.Round(lon[i], digits), Math.Round(lat[i], digits) };
            if (last != null && (double)last[0] == (double)pt[0] && (double)last[1] == (double)pt[1]) continue;
            result.Add(pt); last = pt;
        }
        return result.ToArray();
    }

    // Returns simplified coordinates for any GeoJSON geometry type, rounded to 'digits' decimals.
    // toleranceMeters = 0 keeps every vertex (only rounding is applied).
    public static object SimplifyGeometry(string type, object coordinates, double toleranceMeters, int digits)
    {
        switch (type)
        {
            case "Point":
                var p = AsList(coordinates);
                return new object[] { Math.Round(D(p[0]), digits), Math.Round(D(p[1]), digits) };
            case "LineString":
                return SimplifyPath(coordinates, toleranceMeters, digits, false);
            case "MultiLineString":
                var parts = new List<object>();
                foreach (object part in AsList(coordinates)) parts.Add(SimplifyPath(part, toleranceMeters, digits, false));
                return parts.ToArray();
            case "Polygon":
                var rings = new List<object>();
                foreach (object ring in AsList(coordinates)) { var s = SimplifyPath(ring, toleranceMeters, digits, true); if (s.Length >= 4) rings.Add(s); }
                return rings.ToArray();
            case "MultiPolygon":
                var polys = new List<object>();
                foreach (object poly in AsList(coordinates))
                {
                    var rs = new List<object>();
                    foreach (object ring in AsList(poly)) { var s = SimplifyPath(ring, toleranceMeters, digits, true); if (s.Length >= 4) rs.Add(s); }
                    if (rs.Count > 0) polys.Add(rs.ToArray());
                }
                return polys.ToArray();
        }
        throw new ArgumentException("Unsupported geometry: " + type);
    }

    public static int CountVertices(object coordinates)
    {
        var list = AsList(coordinates);
        if (list.Count == 0) return 0;
        if (list[0] is IEnumerable && !(list[0] is string))
        {
            var first = AsList(list[0]);
            if (first.Count > 0 && (first[0] is IEnumerable) && !(first[0] is string)) { int n = 0; foreach (object o in list) n += CountVertices(o); return n; }
            return list.Count;
        }
        return 1;
    }
}
