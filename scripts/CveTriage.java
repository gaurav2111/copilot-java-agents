import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.regex.*;
import java.util.stream.*;

/**
 * Joins a scanner export with the Maven dependency tree and prints a compact triage table.
 * Input CSV (header required, extra columns ignored, order free):
 *   groupId,artifactId,version,cve,severity,fixVersion
 * Export this from Snyk / Sonatype / Black Duck / Dependabot / Sonar. Most tools can export CSV; map their column names once.
 *
 * Run (from the repository root):
 *   scripts/dep-tree.sh                                  # Gradle -> build/deptree.txt, Maven -> target/deptree.txt
 *   java scripts/CveTriage.java findings.csv build/deptree.txt [--min-severity High]
 * --min-severity leaves out the rows below Critical, High, Medium or Low (a CVSS score counts as its severity class). A row
 * whose severity cannot be read stays in, and the first line says how many there are.
 * Both tree formats are understood (Gradle `dependencies` and Maven `dependency:tree`), auto-detected per line.
 *
 * Output per finding: how it is reached (DIRECT / TRANSITIVE via X / NOT FOUND), resolved version, suggested strategy.
 * "ALREADY RESOLVED" means Gradle/Maven already picks a version >= fix (e.g. via a BOM or constraint): confirm, then
 * tell the scanner it is stale or that it scanned the wrong configuration.
 * "UNRESOLVED" means the build asks for a version it cannot get (Gradle marks it FAILED in the tree, usually because it is
 * not in the offline cache, or because the BOM that would give the version cannot be read): that row is never reported
 * as fixed.
 * "UNKNOWN" replaces "NOT FOUND" when the tree is not whole: scripts/dep-tree.sh marked it as incomplete (the build
 * stopped), or it holds entries the build cannot get, below which nothing is listed. An artifact that is missing from
 * such a tree is not proven absent. For the same reason "ALREADY RESOLVED" is said only of a whole tree: a project can
 * hide another version, and an entry that is a BOM can set one. The strategy then starts with "INCOMPLETE TREE".
 */
public class CveTriage {
    public static void main(String[] args) throws Exception {
        int floor = args.length == 4 && args[2].equals("--min-severity") ? rank(args[3]) : 0;
        if (args.length < 2 || (args.length > 2 && floor == 0)) { System.err.println("usage: CveTriage <findings.csv> <deptree.txt> [--min-severity Critical|High|Medium|Low]"); System.exit(2); }
        List<Map<String, String>> all = readCsv(Paths.get(args[0])), findings = all;
        String scope = "";
        if (floor > 0) {
            findings = all.stream().filter(f -> rank(f.get("severity")) == 0 || rank(f.get("severity")) >= floor).collect(Collectors.toList());
            long unknown = findings.stream().filter(f -> rank(f.get("severity")) == 0).count();
            int below = all.size() - findings.size();
            scope = " at or above " + args[3] + (below > 0 ? ", " + below + " below it left out" : "") + (unknown > 0 ? ", " + unknown + " without a readable severity kept" : "");
        }
        Map<String, List<Hit>> paths = parseTree(Paths.get(args[1]));

        // Not whole: the build stopped, or entries failed. What a failed entry would bring in is missing below it.
        boolean cut = incomplete || !failedEntries.isEmpty();
        String cutWhy = incomplete ? "the build stopped"
                : failedEntries.size() + (failedEntries.size() == 1 ? " entry" : " entries") + (failedIn.isEmpty() ? "" : " in " + String.join(" ", failedIn))
                  + " cannot be resolved, and what would come in below " + (failedEntries.size() == 1 ? "it" : "them") + " is missing";
        System.out.println("CVE TRIAGE (" + findings.size() + " findings" + scope + (cut ? "; INCOMPLETE TREE (" + cutWhy + "): rows marked UNKNOWN or INCOMPLETE TREE cannot be judged" : "") + ")");
        System.out.println("cve | severity | artifact | current -> fix | reach | resolved | via | strategy");
        Set<String> seen = new LinkedHashSet<>();
        for (Map<String, String> f : findings) {
            String ga = f.getOrDefault("groupid", "?") + ":" + f.getOrDefault("artifactid", "?");
            String key = f.getOrDefault("cve", "?") + "|" + ga;
            if (!seen.add(key)) continue;
            List<Hit> hits = paths.getOrDefault(ga, List.of());
            String reach, via, strategy, resolved;
            String fix = f.getOrDefault("fixversion", "?");
            if (hits.isEmpty() && cut) {
                reach = "UNKNOWN"; via = "-"; resolved = "-";
                strategy = "INCOMPLETE TREE: not in the part of the tree that was written, which proves nothing (" + cutWhy + ") - " + NEXT;
            } else if (hits.isEmpty()) {
                reach = "NOT FOUND"; via = "-"; resolved = "-"; strategy = "verify scanner scope (test/provided/plugin/buildscript?) or stale report";
            } else {
                boolean direct = hits.stream().anyMatch(h -> h.direct);
                reach = direct ? "DIRECT" : "TRANSITIVE";
                // a version the build could not get is not a resolved version: it stays out of this column
                resolved = hits.stream().filter(h -> !h.failed).map(h -> h.resolved).filter(Objects::nonNull).distinct().collect(Collectors.joining("/"));
                if (resolved.isEmpty()) resolved = "?";
                // compact: "<module> via <first hop>" (the direct dependency that drags the artifact in), deduplicated
                via = hits.stream().map(h -> {
                    int colon = h.via.indexOf(": ");
                    if (colon < 0) return h.via;                                   // direct: just the module
                    String[] chain = h.via.substring(colon + 2).split(" -> ");
                    return h.via.substring(0, colon) + " via " + chain[0];
                }).distinct().limit(3).collect(Collectors.joining(" ; "));
                boolean viaSpring = hits.stream().anyMatch(h -> h.via.contains("spring-boot") || h.via.contains("org.springframework"));
                List<String> rv = hits.stream().filter(h -> !h.failed).map(h -> h.resolved).filter(Objects::nonNull).distinct().collect(Collectors.toList());
                boolean noFix = fix == null || fix.isBlank() || fix.equals("?");
                String failed = hits.stream().filter(h -> h.failed).map(h -> h.resolved).filter(Objects::nonNull).distinct().collect(Collectors.joining("/"));
                boolean allFixed = !noFix && !rv.isEmpty() && rv.stream().allMatch(v -> compareVersions(v, fix) >= 0);
                boolean someFixed = !noFix && rv.stream().anyMatch(v -> compareVersions(v, fix) >= 0);
                // The flag decides, not the version text: "g:a FAILED" has no version.
                if (hits.stream().anyMatch(h -> h.failed)) {
                    strategy = "UNRESOLVED: the build asks for " + (failed.isEmpty()
                            ? "it and has no version it can resolve (nothing manages it, or its BOM or platform cannot be read)"
                            : failed + " and cannot get it (not in the offline cache, or not in the repository)") + " - " + NEXT;
                } else if (noFix) {
                    strategy = "NO FIXED VERSION published: documented exception with expiry, or replace the library";
                } else if (allFixed && cut) {
                    strategy = "INCOMPLETE TREE: resolved " + resolved + " where it is listed, which is no proof while a part of the tree is missing (" + cutWhy + ") - " + NEXT;
                } else if (allFixed) {
                    strategy = "ALREADY RESOLVED to " + resolved + " everywhere - confirm with dep-path, close as stale/misconfigured scan";
                } else if (someFixed) {
                    String still = hits.stream().filter(h -> !h.failed && h.resolved != null && compareVersions(h.resolved, fix) < 0)
                            .map(h -> moduleOf(h.via)).distinct().collect(Collectors.joining(","));
                    strategy = "PARTIALLY resolved; still vulnerable in " + still + " -> " + (direct ? "bump direct version there" : "add constraint / BOM bump there");
                } else if (direct) {
                    strategy = "bump direct version (version catalog / parent properties)";
                } else {
                    strategy = (viaSpring ? "prefer Spring Boot BOM/platform bump" : (gradle ? "add constraint (dependencies { constraints { } })" : "dependencyManagement override"))
                             + ", then exclusion if still pulled";
                }
            }
            System.out.printf("%s | %s | %s | %s -> %s | %s | %s | %s | %s%n",
                    f.getOrDefault("cve", "?"), f.getOrDefault("severity", "?"), ga,
                    f.getOrDefault("version", "?"), fix, reach, resolved, via, strategy);
        }
    }

    /** 4 critical, 3 high, 2 medium, 1 low, 0 not readable. Scanners write a word or a CVSS score. */
    static int rank(String severity) {
        String s = severity == null ? "" : severity.trim().toLowerCase(Locale.ROOT);
        if (s.matches("(10|[0-9])([.][0-9]+)?")) { double score = Double.parseDouble(s); return score >= 9 ? 4 : score >= 7 ? 3 : score >= 4 ? 2 : score > 0 ? 1 : 0; }
        return s.startsWith("crit") ? 4 : s.startsWith("hi") ? 3 : s.startsWith("med") || s.startsWith("mod") ? 2 : s.startsWith("lo") ? 1 : 0;
    }

    static List<Map<String, String>> readCsv(Path p) throws IOException {
        List<String> lines = Files.readAllLines(p).stream().filter(l -> !l.isBlank()).collect(Collectors.toList());
        String[] header = lines.get(0).split(",");
        List<Map<String, String>> rows = new ArrayList<>();
        for (String l : lines.subList(1, lines.size())) {
            String[] cells = l.split(",", -1);
            Map<String, String> row = new HashMap<>();
            for (int i = 0; i < header.length && i < cells.length; i++)
                row.put(header[i].trim().toLowerCase().replace(" ", "").replace("_", ""), cells[i].trim().replace("\"", ""));
            rows.add(row);
        }
        return rows;
    }

    static boolean gradle = false;
    static boolean incomplete = false;    // scripts/dep-tree.sh ends the file with "# INCOMPLETE" when the build stopped
    static final Set<String> failedEntries = new LinkedHashSet<>();   // what the build cannot get ("g:a:v"), each once
    static final Set<String> failedIn = new LinkedHashSet<>();        // the projects that hold them (Gradle)
    static final String NEXT = "scripts/dep-tree.sh prints the cause or the one online run; after that, the tree and the triage again";

    /** "via" is "<module>" for a direct dependency and "<module>: a -> b" for a transitive one. */
    static String moduleOf(String via) { int c = via.indexOf(": "); return c < 0 ? via : via.substring(0, c); }

    static final class Hit {
        final boolean direct; final String via; final String resolved; final boolean failed;
        Hit(boolean direct, String via, String resolved) { this(direct, via, resolved, false); }
        Hit(boolean direct, String via, String resolved, boolean failed) { this.direct = direct; this.via = via; this.resolved = resolved; this.failed = failed; }
    }

    /** groupId:artifactId -> hits. Understands Maven dependency:tree text and Gradle `dependencies` output. */
    static Map<String, List<Hit>> parseTree(Path p) throws IOException {
        Map<String, List<Hit>> out = new HashMap<>();
        // Maven: "[INFO] +- g:a:jar:v:scope", with a classifier "g:a:jar:classifier:v:scope" (prefix groups of 3 chars).
        // Gradle: "+--- g:a:v -> v2 (*)" (prefix groups of 5).
        Pattern maven = Pattern.compile("^([|+\\\\` -]*)([^:\\s]+):([^:\\s]+):[^:\\s]+((?::[^:\\s]+)+)");
        Pattern gradleLine = Pattern.compile("^([| ]*)[+\\\\]--- (.+)$");
        Pattern gradleHeader = Pattern.compile("^(?:Root p|P)roject '?(:?[^']*)'?");
        String module = "?";
        Deque<String> stack = new ArrayDeque<>();
        for (String raw : Files.readAllLines(p)) {
            if (raw.startsWith("# INCOMPLETE")) { incomplete = true; continue; }
            if (raw.startsWith("# UNRESOLVED: ")) { failedEntries.add(raw.substring(14).trim()); continue; }   // Maven, from scripts/dep-tree.sh
            String line = raw.replaceFirst("^\\[INFO\\] ", "");
            Matcher gh = gradleHeader.matcher(line);
            if (gh.find() && !line.contains("---")) { module = gh.group(1).isEmpty() ? "root" : gh.group(1); stack.clear(); gradle = true; continue; }
            Matcher g = gradleLine.matcher(line);
            if (g.find()) {
                gradle = true;
                int depth = g.group(1).length() / 5 + 1;
                String body = g.group(2).replaceAll("\\s*\\([*cn]\\)\\s*$", "").trim();
                boolean failed = body.endsWith(" FAILED");                 // Gradle could not resolve this version
                if (failed) body = body.substring(0, body.length() - 7).trim();
                // "g:a:1.0 -> 1.1": another version; "g:a:1.0 -> g2:b:2.0" or "-> project :x": g2:b or the project replaces it,
                // and then that is what the classpath holds.
                String[] arrow = body.split("\\s+->\\s+");
                boolean replaced = arrow.length > 1 && (arrow[1].contains(":") || arrow[1].startsWith("project "));
                String what = replaced ? arrow[1].trim() : arrow[0];
                String ga, resolved;
                if (what.startsWith("project ")) { ga = "project" + what.substring(8).trim(); resolved = null; }
                else {
                    String[] parts = what.split(":");
                    if (parts.length < 2) continue;
                    ga = parts[0] + ":" + parts[1];
                    resolved = arrow.length > 1 && !replaced ? arrow[1].trim() : parts.length > 2 ? parts[2] : null;
                }
                if (failed) { failedEntries.add(resolved == null ? ga : ga + ":" + resolved); failedIn.add(module); }
                while (stack.size() >= depth) stack.pollLast();
                stack.addLast(ga + (resolved != null ? ":" + resolved : ""));
                boolean direct = depth == 1;
                String via = direct ? module : module + ": " + String.join(" -> ", stack);
                out.computeIfAbsent(ga, k -> new ArrayList<>()).add(new Hit(direct, via, resolved, failed));
                continue;
            }
            Matcher m = maven.matcher(line);
            if (!m.find()) continue;
            String ga = m.group(2) + ":" + m.group(3);
            if (m.group(1).isBlank()) { module = ga; stack.clear(); continue; }   // reactor module header line
            int depth = m.group(1).length() / 3;
            String[] rest = m.group(4).substring(1).split(":");                 // [classifier,] version, scope
            String version = rest.length > 1 ? rest[rest.length - 2] : rest[0];
            while (stack.size() >= depth) stack.pollLast();
            stack.addLast(ga + ":" + version);
            boolean direct = depth <= 1;
            String via = direct ? module : module + ": " + String.join(" -> ", stack);
            out.computeIfAbsent(ga, k -> new ArrayList<>()).add(new Hit(direct, via, version));
        }
        return out;
    }

    /** numeric-aware compare of dotted versions; non-numeric parts compared as strings; 1.30 < 2.0, 2.15.3 > 2.15 */
    static int compareVersions(String a, String b) {
        String[] x = a.replaceAll("[^0-9A-Za-z.]", ".").split("\\."), y = b.replaceAll("[^0-9A-Za-z.]", ".").split("\\.");
        for (int i = 0; i < Math.max(x.length, y.length); i++) {
            String p = i < x.length ? x[i] : "0", q = i < y.length ? y[i] : "0";
            int c;
            try { c = Integer.compare(Integer.parseInt(p), Integer.parseInt(q)); } catch (NumberFormatException e) { c = p.compareTo(q); }
            if (c != 0) return c;
        }
        return 0;
    }
}
