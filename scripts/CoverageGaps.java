import javax.xml.stream.XMLInputFactory;
import javax.xml.stream.XMLStreamConstants;
import javax.xml.stream.XMLStreamReader;
import java.io.BufferedInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.*;
import java.util.*;
import java.util.stream.*;

/**
 * Turns one or more JaCoCo XML reports into a short, ranked list of under-covered classes
 * with their uncovered methods, so an agent never has to read the raw report.
 *
 * Run (JDK 11+, no build needed). Gradle reports live at <module>/build/reports/jacoco/test/jacocoTestReport.xml
 * (XML output must be enabled: reports.xml.required = true); Maven at <module>/target/site/jacoco/jacoco.xml.
 *   java scripts/CoverageGaps.java all 70 15                                           # every report under the repo (both layouts)
 *   java scripts/CoverageGaps.java order-service/build/reports/jacoco/test/jacocoTestReport.xml 80 10
 *   java scripts/CoverageGaps.java order-service/target/site/jacoco/jacoco.xml
 *   java scripts/CoverageGaps.java all --class OrderService                            # one class, whatever its coverage
 *
 * Ranking: (missed branches + missed lines) weighted by complexity, so big risky classes come first,
 * not DTOs with one uncovered getter. Classes matching EXCLUDE are skipped (edit the list for your repo).
 *
 * "all" looks where the two build tools write: <module>/build/reports/jacoco/ and, under <module>/target/, in site/,
 * reports/ and directories named after jacoco or coverage. It does not enter src/ next to a build file, directories
 * whose name starts with a dot, node_modules, or the rest of the build output. A report anywhere else: pass its path.
 * "**" means the same, but java.exe on Windows replaces it by the file names of the folder before this program sees it.
 */
public class CoverageGaps {
    static final List<String> EXCLUDE = List.of(
            "Application", "Config", "Configuration", "Properties", "Dto", "DTO", "Request", "Response",
            "Entity", "Constants", "Exception", "Mapper$", "MapperImpl", "Builder", "package-info", "$$", "_");

    public static void main(String[] args) throws Exception {
        String usage = "usage: CoverageGaps <jacoco.xml | all> [thresholdPct] [topN] [--class Name]";
        List<String> pos = new ArrayList<>(); String wantClass = null;
        for (int i = 0; i < args.length; i++) {
            if (args[i].equals("--class")) { if (++i >= args.length) { System.err.println(usage); System.exit(2); } wantClass = args[i]; }
            else pos.add(args[i]);
        }
        if (pos.isEmpty() || pos.size() > 3 || !pos.stream().skip(1).allMatch(a -> a.matches("[0-9]{1,6}"))) { System.err.println(usage); System.exit(2); }
        int threshold = pos.size() > 1 ? Integer.parseInt(pos.get(1)) : 70;
        int topN = pos.size() > 2 ? Integer.parseInt(pos.get(2)) : 15;

        List<Path> reports = resolve(pos.get(0));
        if (reports.isEmpty()) { System.err.println("no jacoco.xml found for " + pos.get(0) + " (run mvn verify with jacoco first)"); System.exit(1); }

        List<Gap> gaps = new ArrayList<>(), named = new ArrayList<>();
        long totalLines = 0, missedLines = 0, totalBranches = 0, missedBranches = 0;
        for (Path r : reports) {
            String module = moduleOf(r);
            for (Cls c : read(r)) {
                String name = c.name.replace('/', '.');
                Counter line = c.line, br = c.branch, cx = c.complexity;
                int pct = line.total() == 0 ? 100 : (int) Math.round(100.0 * line.covered / line.total());
                double score = (br.missed * 2.0 + line.missed) * Math.max(1, Math.log1p(cx.total()));
                Gap g = new Gap(module, name, pct, line, br, cx.total(), c.uncovered, score);
                if (wantClass != null && isNamed(name, wantClass)) named.add(g);
                if (EXCLUDE.stream().anyMatch(name::contains)) continue;
                totalLines += line.total(); missedLines += line.missed; totalBranches += br.total(); missedBranches += br.missed;
                if (line.total() == 0) continue;
                if (pct >= threshold) continue;
                gaps.add(g);
            }
        }
        if (wantClass != null) {
            if (named.isEmpty()) { System.out.println("COVERAGE CLASS " + wantClass + ": no class of that name in " + reports.size() + " report(s)"); System.exit(1); }
            System.out.println("COVERAGE CLASS " + wantClass + " (module | class | line% | missed lines | missed branches | complexity | uncovered methods):");
            for (Gap g : named) System.out.printf("%s | %s | %d%% | %d | %d | %d | %s%n", g.module, g.cls, g.pct, g.line.missed, g.branch.missed, g.complexity, methods(g));
            return;
        }
        gaps.sort(Comparator.comparingDouble((Gap g) -> -g.score));
        System.out.printf("COVERAGE SUMMARY: lines %d/%d (%.1f%%), branches %d/%d (%.1f%%), reports=%d, classes below %d%%=%d%n",
                totalLines - missedLines, totalLines, pct(totalLines - missedLines, totalLines),
                totalBranches - missedBranches, totalBranches, pct(totalBranches - missedBranches, totalBranches),
                reports.size(), threshold, gaps.size());
        System.out.println("TOP " + Math.min(topN, gaps.size()) + " TARGETS (rank | module | class | line% | missed lines | missed branches | complexity | uncovered methods):");
        int k = 1;
        for (Gap g : gaps.stream().limit(topN).collect(Collectors.toList()))
            System.out.printf("%2d | %s | %s | %d%% | %d | %d | %d | %s%n", k++, g.module, g.cls, g.pct, g.line.missed, g.branch.missed, g.complexity, methods(g));
    }

    static String methods(Gap g) {
        return g.methods.isEmpty() ? "-" : String.join(", ", g.methods.subList(0, Math.min(8, g.methods.size())))
                + (g.methods.size() > 8 ? " +" + (g.methods.size() - 8) + " more" : "");
    }

    /** the class itself by simple or full name, and its nested classes */
    static boolean isNamed(String name, String want) {
        String simple = name.substring(name.lastIndexOf('.') + 1);
        return name.equals(want) || simple.equals(want) || simple.startsWith(want + "$") || name.startsWith(want + "$");
    }

    /** Path as text with forward slashes, so the "/build/reports/jacoco/" style tests also hold on Windows. */
    static String slash(Path p) { return p.toString().replace('\\', '/'); }

    static List<Path> resolve(String arg) {
        if (arg.contains("*") || (arg.equals("all") && !Files.isRegularFile(Paths.get(arg)))) {
            List<Path> out = new ArrayList<>();
            find(Paths.get("."), PROJECT, out);
            Collections.sort(out);
            return out;
        }
        Path p = Paths.get(arg);
        return Files.exists(p) ? List.of(p) : List.of();
    }

    /** Maven: jacoco.xml under target/. Gradle: any XML under build/reports/jacoco/. The path is taken as slash() returns it. */
    static boolean isReport(String name, String full) {
        return name.endsWith(".xml") && ((name.equals("jacoco.xml") && full.contains("/target/")) || full.contains("/build/reports/jacoco/"));
    }

    /** where the walk is: among modules and sources, or at some depth inside a build output directory */
    static final int PROJECT = 0, GRADLE_OUT = 1, GRADLE_REPORTS = 2, MAVEN_OUT = 3, MAVEN_SITE = 4, REPORT_DIR = 5;

    /**
     * Collects the report files below dir. Which files count is unchanged from the full walk this replaces (jacoco.xml
     * under target/, any .xml under build/reports/jacoco/); the walk only stops entering directories that hold class
     * files, caches, sources or the HTML pages of a report, which is where nearly all files of a large build are.
     */
    static void find(Path dir, int where, List<Path> out) {
        List<Path> subdirs = new ArrayList<>(); boolean buildFile = false, reportHere = false;
        try (DirectoryStream<Path> entries = Files.newDirectoryStream(dir)) {
            for (Path p : entries) {
                String n = p.getFileName().toString();
                if (Files.isDirectory(p, LinkOption.NOFOLLOW_LINKS)) { subdirs.add(p); continue; }
                if (n.equals("build.gradle") || n.equals("build.gradle.kts") || n.equals("pom.xml")) buildFile = true;
                if (!n.endsWith(".xml")) continue;
                if (isReport(n, slash(p))) { out.add(p); reportHere = true; }
            }
        } catch (IOException | DirectoryIteratorException e) { return; }   // unreadable directory: nothing to report from it
        if (reportHere) return;                                            // below a report file are only the HTML pages of that report
        if (buildFile && (where == GRADLE_OUT || where == MAVEN_OUT)) where = PROJECT;   // a module that is itself named build or target
        for (Path d : subdirs) {
            String n = d.getFileName().toString(), low = n.toLowerCase(Locale.ROOT);
            boolean coverageName = low.contains("jacoco") || low.contains("coverage");
            switch (where) {
                case PROJECT:
                    if (n.startsWith(".") || n.equals("node_modules") || (buildFile && n.equals("src"))) break;
                    find(d, n.equals("build") ? GRADLE_OUT : n.equals("target") ? MAVEN_OUT : PROJECT, out); break;
                case GRADLE_OUT: if (n.equals("reports")) find(d, GRADLE_REPORTS, out); break;
                case GRADLE_REPORTS: if (n.equals("jacoco")) find(d, REPORT_DIR, out); break;
                case MAVEN_OUT: if (n.equals("site") || n.equals("reports")) find(d, MAVEN_SITE, out); else if (coverageName) find(d, REPORT_DIR, out); break;
                case MAVEN_SITE: if (coverageName) find(d, REPORT_DIR, out); break;
                default: if (!n.equals("html")) find(d, REPORT_DIR, out);
            }
        }
    }

    /**
     * Reads the class and method counters of one report as a stream. The line-by-line part of a report (sourcefile
     * elements, usually most of the file) is passed over without building anything in memory.
     */
    static List<Cls> read(Path report) throws Exception {
        XMLInputFactory f = XMLInputFactory.newFactory();
        f.setProperty(XMLInputFactory.SUPPORT_DTD, false);                      // the report names report.dtd, which is not on disk
        f.setProperty(XMLInputFactory.IS_SUPPORTING_EXTERNAL_ENTITIES, false);
        List<Cls> out = new ArrayList<>();
        try (InputStream in = new BufferedInputStream(Files.newInputStream(report), 1 << 16)) {
            XMLStreamReader x = f.createXMLStreamReader(in);
            Cls cls = null; int depth = 0, classDepth = -1, methodDepth = -1;
            String method = null; Counter methodLine = null;
            while (x.hasNext()) {
                int ev = x.next();
                if (ev == XMLStreamConstants.START_ELEMENT) {
                    depth++;
                    String n = x.getLocalName();
                    if (n.equals("class")) { cls = new Cls(x.getAttributeValue(null, "name")); classDepth = depth; }
                    else if (cls != null && n.equals("method")) { method = x.getAttributeValue(null, "name"); methodLine = null; methodDepth = depth; }
                    else if (cls != null && n.equals("counter")) {
                        String type = x.getAttributeValue(null, "type");
                        if (methodDepth > 0) {
                            if (depth == methodDepth + 1 && methodLine == null && "LINE".equals(type)) methodLine = counter(x);
                        } else if (depth == classDepth + 1) {
                            if ("LINE".equals(type)) { if (cls.line == NONE) cls.line = counter(x); }
                            else if ("BRANCH".equals(type)) { if (cls.branch == NONE) cls.branch = counter(x); }
                            else if ("COMPLEXITY".equals(type)) { if (cls.complexity == NONE) cls.complexity = counter(x); }
                        }
                    }
                } else if (ev == XMLStreamConstants.END_ELEMENT) {
                    if (depth == methodDepth) {
                        if (methodLine != null && methodLine.total() > 0 && methodLine.covered == 0 && !method.equals("<init>") && !method.equals("<clinit>"))
                            cls.uncovered.add(method + "(" + methodLine.total() + "L)");
                        methodDepth = -1;
                    } else if (depth == classDepth) { out.add(cls); cls = null; classDepth = -1; }
                    depth--;
                }
            }
            x.close();
        }
        return out;
    }
    static Counter counter(XMLStreamReader x) { return new Counter(Integer.parseInt(x.getAttributeValue(null, "missed")), Integer.parseInt(x.getAttributeValue(null, "covered"))); }

    static double pct(long a, long b) { return b == 0 ? 100.0 : 100.0 * a / b; }

    /** module = path component just before "target" or "build"; "." when the report is at the root. */
    static String moduleOf(Path r) {
        Path abs = r.toAbsolutePath().normalize();
        for (int i = abs.getNameCount() - 1; i > 0; i--) {
            String n = abs.getName(i).toString();
            if (n.equals("target") || n.equals("build")) {
                String m = slash(abs.getRoot().resolve(abs.subpath(0, i)));
                try { m = slash(Paths.get(".").toAbsolutePath().normalize().relativize(abs.getRoot().resolve(abs.subpath(0, i)))); } catch (Exception ignored) {}
                return m.isEmpty() ? "." : m;
            }
        }
        return r.getParent() == null ? "." : slash(r.getParent());
    }

    static final Counter NONE = new Counter(0, 0);
    static final class Counter { final int missed, covered; Counter(int m, int c) { missed = m; covered = c; } int total() { return missed + covered; } }
    static final class Cls {
        final String name; Counter line = NONE, branch = NONE, complexity = NONE; final List<String> uncovered = new ArrayList<>();
        Cls(String name) { this.name = name; }
    }
    static final class Gap {
        final String module, cls; final int pct, complexity; final Counter line, branch; final List<String> methods; final double score;
        Gap(String module, String cls, int pct, Counter line, Counter branch, int complexity, List<String> methods, double score) {
            this.module = module; this.cls = cls; this.pct = pct; this.line = line; this.branch = branch; this.complexity = complexity; this.methods = methods; this.score = score; }
    }
}
