import java.io.IOException;
import java.net.URI;
import java.net.http.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.regex.*;
import java.util.stream.*;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.*;

/**
 * Answers: "which release of the BOM this build declares manages a fixed version of this artifact, and how big is
 * that hop?" Reads BOM POMs from the artifact repository (your mirror), never guesses, never searches the web.
 *
 *   java scripts/BomFix.java <group:artifact> <fixedVersion> [--module <gradle project>] [--resolved <version>] [--bom g:a:v] [--repo URL] [--max 40] [--insecure]
 *                            [--smallest-hop] [--refresh]
 *   --module runs dependencyInsight for that project to learn the version the build actually resolves (Gradle); the version
 *   counts as unknown when that classpath holds an entry the build cannot get, because the entry could change it;
 *   --resolved passes it by hand (Maven, or when you already ran dep-path.sh). With neither, only the BOM is examined.
 *   <fixedVersion> 0: no particular version is wanted. It only says which BOM manages the artifact and gives no verdict.
 *   --via <parentG:parentA:parentV>: the artifact is TRANSITIVE, pulled in by that direct dependency. Instead of BOMs, walk
 *   newer versions of the parent and report the first one that ships the artifact at or above the fix (depth 2 through
 *   the parent's own dependencies, versions resolved through its POM hierarchy). That is the aligned fix; a constraint
 *   on the child is the fallback.
 *   java scripts/BomFix.java org.apache.tomcat.embed:tomcat-embed-core 10.1.60
 *   java scripts/BomFix.java org.yaml:snakeyaml 2.0 --bom org.springframework.boot:spring-boot-dependencies:2.7.18
 *   --smallest-hop stops at the first (smallest) hop that fixes it instead of listing one per hop size; cve-flow.sh passes it.
 *   --refresh reads nothing from the POM cache (it is rewritten); use it when a release was published in the last 24 hours.
 *
 * Where a POM comes from, in this order: the Gradle module cache (GRADLE_USER_HOME or ~/.gradle) and ~/.m2/repository,
 * which hold what the build already resolved; the POM cache <user home>/.cache/bomfix/<8 hex of the repository URL>/<path>;
 * the repository. Release POMs stay cached, maven-metadata.xml for 24 hours, failed or non-XML answers are never stored.
 * The cache lives outside the project so that a clean build keeps it and every repository on the machine shares it.
 * BOMFIX_CACHE_DIR moves it; if the home folder cannot be written, build/cve/pom-cache is used. Deleting the folder is safe.
 * BOMFIX_CACHE=off turns both local sources off: every read is a request. BOMFIX_TRACE=1 prints the counts to stderr.
 * Every request has a 30 second limit. A request the repository fails (anything but 200 or 404) is retried once; if it
 * fails again no further request is sent, the output says CANNOT READ instead of proposing anything from what is
 * missing, and the exit status is 3. One exception: HTTP 403 for a single POM means the repository blocks that release
 * by policy. The build could not download it either, so the release is skipped, the run goes on, and a NOTE line at the
 * end counts the refused POMs.
 *
 * BOM detection without --bom: mavenBom/platform/enforcedPlatform coordinates in the Gradle build files, Maven
 * <parent> or <dependencyManagement> imports, and the Spring Boot plugin version when the dependency-management
 * plugin is applied (that implies spring-boot-dependencies at the plugin version).
 * Repository: --repo, else REPO_URL env, else Maven Central. Basic auth via REPO_USER / REPO_TOKEN env.
 * TLS behind a re-signing proxy: pass -Djavax.net.ssl.trustStore=<store> (the one Gradle uses) to java; --insecure is for a quick test only.
 * Managed version lookup follows <parent> and imported BOMs (scope import) two levels deep, so Jackson under
 * spring-boot-dependencies (via jackson-bom) is found.
 *
 * Output: for each declared BOM, the first release per hop size (patch / minor / major) that manages >= fixedVersion,
 * the property name that carries the version (for an override), and the collateral: how many other managed versions
 * move with that bump, with the first few named.
 */
public class BomFix {
    static HttpClient HTTP;                 // built on the first request: a run answered from disk never needs it
    static javax.net.ssl.SSLContext INSECURE_TLS;
    static HttpClient http() {
        if (HTTP == null) {
            HttpClient.Builder hb = HttpClient.newBuilder().followRedirects(HttpClient.Redirect.NORMAL).proxy(java.net.ProxySelector.getDefault()).connectTimeout(java.time.Duration.ofSeconds(15));
            if (INSECURE_TLS != null) hb.sslContext(INSECURE_TLS);
            HTTP = hb.build();
        }
        return HTTP;
    }
    /** --insecure: TESTING ONLY. Skips certificate checks for this read-only metadata fetch when a proxy re-signs TLS and
     *  the JDK truststore lacks its certificate. The proper fix is -Djavax.net.ssl.trustStore=<the store Gradle uses>. */
    static void insecure() throws Exception {
        javax.net.ssl.TrustManager[] trustAll = { new javax.net.ssl.X509TrustManager() {
            public java.security.cert.X509Certificate[] getAcceptedIssuers() { return new java.security.cert.X509Certificate[0]; }
            public void checkClientTrusted(java.security.cert.X509Certificate[] c, String a) { }
            public void checkServerTrusted(java.security.cert.X509Certificate[] c, String a) { } } };
        javax.net.ssl.SSLContext ctx = javax.net.ssl.SSLContext.getInstance("TLS"); ctx.init(null, trustAll, new java.security.SecureRandom());
        INSECURE_TLS = ctx; HTTP = null;
        System.out.println("WARNING: --insecure: TLS certificates are NOT verified for this run. Testing only.");
    }
    static String lastError = null;   // why the last fetch failed, for the report
    static String repo = Optional.ofNullable(System.getenv("REPO_URL")).orElse("https://repo1.maven.org/maven2");
    static final Map<String, Document> POM_CACHE = new HashMap<>();
    static final boolean LOCAL_OFF = "off".equalsIgnoreCase(System.getenv("BOMFIX_CACHE"));
    static boolean refresh = false;
    static int netRequests = 0, cacheHits = 0, localHits = 0;
    static int pomsFromRepo = 0;      // POMs this repository answered, in this run or (from the cache) an earlier one
    static int refused = 0;           // POMs the repository answered with 403: blocked releases, skipped
    static String firstRefused = null;
    static String repoDown = null;    // set once a request failed twice: no further request is sent in this run
    /** Thrown instead of returning "not found" when the repository itself failed, so that a missing answer is never
     *  mistaken for "this release does not manage the artifact". */
    static final class RepoDown extends RuntimeException {
        private static final long serialVersionUID = 1L;
        RepoDown(String cause) { super(cause, null, false, false); }
    }

    public static void main(String[] args) throws Exception {
        if (args.length < 2) { System.err.println("usage: BomFix <group:artifact> <fixedVersion> [--bom g:a:v] [--repo URL] [--max N]"); System.exit(2); }
        String[] ga = args[0].split(":"); String fix = args[1]; List<String> boms = new ArrayList<>(); int max = 40; String module = null; String resolved = null; String via = null; boolean smallestHop = false;
        if ("1".equals(System.getenv("BOMFIX_TRACE"))) Runtime.getRuntime().addShutdownHook(new Thread(() -> System.err.println("BOMFIX net: " + netRequests + " requests, " + cacheHits + " cache hits, " + localHits + " local-repository hits" + (cacheRoot != null ? "; cache " + cacheRoot : ""))));
        for (int i = 2; i < args.length; i++) switch (args[i]) { case "--refresh": refresh = true; break; case "--smallest-hop": smallestHop = true; break; case "--bom": boms.add(args[++i]); break; case "--repo": repo = args[++i]; System.setProperty("bomfix.repoArg", "1"); break; case "--max": max = Integer.parseInt(args[++i]); break; case "--insecure": insecure(); break; case "--module": module = args[++i]; break; case "--resolved": resolved = args[++i]; break; case "--via": via = args[++i]; break; }
        String[] insight = module != null && resolved == null ? resolvedFromGradle(module, ga[0], ga[1]) : new String[]{resolved, ""};
        resolved = insight[0]; String reasons = insight[1];
        boolean originOnly = "0".equals(fix);     // every version is "at or above" 0: a verdict would clear a vulnerable one
        if (resolved != null) {
            int cmp = compareVersions(resolved, fix);
            System.out.printf("RESOLVED in the build%s: %s %s%s%n", module != null ? " (" + module + ", runtimeClasspath)" : "", ga[1], resolved, reasons.isEmpty() ? "" : "  [" + reasons + "]");
            if (cmp >= 0 && !originOnly) System.out.println("  VERDICT: already at or above the fix in the build. The scanner report is stale or from another build or module: rebuild, rescan, and compare with XrayToFindings --diff. No build change needed.");
        } else if (module == null) System.out.println("RESOLVED in the build: unknown (pass --module <project> or --resolved <version>; without it the verdict below is about the BOM only)");
        else System.out.println("RESOLVED in the build (" + module + ", runtimeClasspath): unknown, " + reasons + ". The verdict below is about the BOM only.");
        repo = repo.replaceAll("/+$", "");
        if (via != null) { parentMode(via, ga, fix, resolved, max, smallestHop); finish(); return; }
        if (boms.isEmpty()) boms = detectBoms();
        if (boms.isEmpty()) { System.out.println("BOMFIX: no BOM or platform declared in this build; " + args[0] + " is not managed" + (originOnly ? "." : ", bump it directly to " + fix + ".")); return; }
        System.out.printf("BOMFIX %s %s   repository %s%s%n", args[0], originOnly ? "-> which BOM manages it" : "-> at least " + fix, repo, System.getenv("REPO_URL") == null && System.getProperty("bomfix.repoArg") == null ? "  (default; set REPO_URL to your mirror)" : "");
        for (String bom : boms) {
            String[] b = bom.split(":"); if (b.length < 3) { System.out.println("  skip " + bom + " (no version)"); continue; }
            String current = b[2];
            lastError = null;
            Document declared; try { declared = pom(b[0], b[1], current); } catch (RepoDown e) { declared = null; lastError = e.getMessage(); }
            if (declared == null) {
                System.out.printf("  BOM %s:%s %s: CANNOT READ ITS POM -> %s%n", b[0], b[1], current, lastError == null ? "unknown error" : lastError);
                System.out.println("    nothing below is evaluated for this BOM. Fix: REPO_URL=https://<mirror>/<repo> (the repository that proxies Maven Central), REPO_USER/REPO_TOKEN if it needs a login, or run from a network that can reach it.");
                continue;
            }
            try {
                String managedNow = managedVersion(b[0], b[1], current, ga[0], ga[1], 0);
                System.out.printf("  BOM %s:%s %s manages %s: %s%n", b[0], b[1], current, ga[1], managedNow == null ? "not managed by this BOM (searched its dependencyManagement, parent and imported BOMs two levels deep)" : managedNow);
                if (managedNow == null) continue;
                if (originOnly) {
                    if (resolved != null) System.out.println(managedNow.equals(resolved) ? "    this is the version in use" : "    the build uses " + resolved + ": this BOM does not set it");
                    continue;
                }
                if (compareVersions(managedNow, fix) >= 0) {
                    if (resolved != null && compareVersions(resolved, fix) < 0)
                        System.out.printf("    VERDICT: the BOM already manages %s but the build resolves %s. Something overrides the BOM: a version property (%s), a dependencyManagement entry, a constraint, a force, a version written on the dependency, or a BOM imported after this one. Find it: scripts/dep-path.sh %s:%s <module> (selection reason and 'Version catalog / constraints' section). Bumping the BOM will change nothing.%n", managedNow, resolved, Optional.ofNullable(propertyFor(b[0], b[1], current, ga[0], ga[1])).orElse("?"), ga[0], ga[1]);
                    else if (resolved == null)
                        System.out.println("    the BOM already manages a fixed version; whether the build uses it depends on overrides: rerun with --module <project> to compare with the resolved version");
                    else System.out.println("    consistent: BOM and build both at or above the fix");
                    continue;
                }
                lastError = null;             // the message below is about this read only
                List<String> versions = availableVersions(b[0], b[1]).stream().filter(v -> compareVersions(v, current) > 0 && !v.matches("(?i).*(SNAPSHOT|M\\d|RC\\d|alpha|beta).*")).sorted(BomFix::compareVersions).collect(Collectors.toList());
                if (versions.isEmpty()) { System.out.println("    no newer release found" + (lastError != null ? " (" + lastError + ")" : " in the repository metadata")); continue; }
                String[] cur = current.split("\\.");
                // Group releases by major.minor line. For each line check its NEWEST release first: if that one does not
                // manage the fix, no older release of the line does, and the whole line is skipped in one POM read.
                Map<String, List<String>> lines = new LinkedHashMap<>();
                for (String v : versions) { String[] parts = v.split("\\."); lines.computeIfAbsent(parts[0] + "." + (parts.length > 1 ? parts[1] : "0"), k -> new ArrayList<>()).add(v); }
                Map<String, String> firstPerHop = new LinkedHashMap<>(); int checked = 0; String propName = null; boolean budgetHit = false;
                for (Map.Entry<String, List<String>> line : lines.entrySet()) {
                    List<String> rel = line.getValue(); String newest = rel.get(rel.size() - 1);
                    String hop = hop(cur, newest.split("\\."));
                    if (firstPerHop.containsKey(hop)) continue;
                    if (checked++ >= max) { budgetHit = true; break; }
                    String mvNewest = managedVersion(b[0], b[1], newest, ga[0], ga[1], 0);
                    if (mvNewest == null || compareVersions(mvNewest, fix) < 0) continue;      // whole line too old
                    String found = newest, mvFound = mvNewest;
                    for (String v : rel) {                                                         // oldest first: the first that satisfies
                        if (checked++ >= max) { budgetHit = true; break; }
                        String mv = managedVersion(b[0], b[1], v, ga[0], ga[1], 0);
                        if (mv != null && compareVersions(mv, fix) >= 0) { found = v; mvFound = mv; break; }
                    }
                    firstPerHop.put(hop, found + " (manages " + mvFound + ")");
                    if (propName == null) propName = propertyFor(b[0], b[1], found, ga[0], ga[1]);
                    if (firstPerHop.size() == (smallestHop ? 1 : 3)) break;      // lines come in rising order: the first hop found is the smallest
                }
                if (firstPerHop.isEmpty()) { System.out.println("    no release of this BOM manages >= " + fix + (budgetHit ? " within the first " + max + " POM reads (rerun with --max " + (max * 3) + ")" : " (all " + lines.size() + " release lines checked)") + "; use a property override or a constraint, and flag it as debt"); }
                for (Map.Entry<String, String> e : firstPerHop.entrySet()) {
                    String v = e.getValue().split(" ")[0];
                    System.out.printf("    %-6s hop: %s%s%n", e.getKey(), e.getValue(), e.getKey().equals("patch") ? "   <- proposed" : "   (needs a decision)");
                    Map<String, String> before = managedMap(b[0], b[1], current), after = managedMap(b[0], b[1], v);
                    List<String> moved = after.entrySet().stream().filter(x -> before.containsKey(x.getKey()) && !before.get(x.getKey()).equals(x.getValue())).map(x -> x.getKey() + " " + before.get(x.getKey()) + "->" + x.getValue()).sorted().collect(Collectors.toList());
                    long added = after.keySet().stream().filter(k -> !before.containsKey(k)).count();
                    System.out.printf("           collateral: %d managed versions move, %d new; e.g. %s%n", moved.size(), added, moved.stream().limit(5).collect(Collectors.joining(", ")));
                }
                if (propName == null) propName = propertyFor(b[0], b[1], current, ga[0], ga[1]);
                if (propName != null) {
                    String bare = propName.replaceAll(" \\(.*\\)$", "");
                    if (propName.contains("imported")) System.out.printf("    override if no acceptable hop: %s is managed through an imported BOM; raise that BOM, e.g. ext['%s'] = '<newer %s version containing %s %s>'  (never pin %s alone: the other artifacts of that BOM would stay behind)%n", ga[1], bare, bare.replace(".version", ""), ga[1], fix, ga[1]);
                    else System.out.printf("    override property if no acceptable hop: ext['%s'] = '%s'  (Gradle, dependency-management plugin) / <%s>%s</%s> (Maven)%n", bare, fix, bare, fix, bare);
                }
            } catch (RepoDown e) {
                System.out.printf("    CANNOT READ THE REPOSITORY -> %s%n", e.getMessage());
                System.out.println("    the evaluation of this BOM stopped there and proposes nothing. Fix: REPO_URL=https://<mirror>/<repo> (the repository that proxies Maven Central), REPO_USER/REPO_TOKEN if it needs a login, or run from a network that can reach it.");
            }
        }
        finish();
    }
    /** The closing lines and the exit status. When several POM requests were refused and the repository has never
     *  answered one, in this run or an earlier one, the cause is access to the repository and not a policy on single releases. */
    static void finish() {
        if (refused >= 3 && pomsFromRepo == 0 && repoDown == null) {
            repoDown = firstRefused + " (every POM request was refused)";
            System.out.printf("CANNOT READ THE REPOSITORY -> %s%n", repoDown);
        } else if (refused > 0) {
            System.out.printf("NOTE: REFUSED BY THE REPOSITORY: %d POM%s, first: %s. A release whose POM is refused cannot be downloaded by the build either, so it was skipped; a smaller hop may exist that the repository does not allow.%n", refused, refused == 1 ? "" : "s", firstRefused);
        }
        if (repoDown != null) System.exit(3);
    }

    /** runs dependencyInsight for the project and returns {resolvedVersion or null, selection reasons or why it is unknown} */
    static String[] resolvedFromGradle(String module, String group, String artifact) {
        String path = module.startsWith(":") ? module : ":" + module.replace('/', ':');
        String wrapper = Files.exists(Paths.get("gradlew")) ? (System.getProperty("os.name").toLowerCase().contains("win") ? "gradlew.bat" : "./gradlew") : "gradle";
        // the pack's init script also names the entries of the classpath that the build cannot get ("AGENT-UNRESOLVED <n> <first three>")
        String init = "scripts/deps-init.gradle";
        List<String> cmd = new ArrayList<>(List.of(wrapper, "--offline", "-q", "--console=plain"));
        if (Files.exists(Paths.get(init))) cmd.addAll(List.of("-I", init, path + ":agentDepInsight", "-Pagent.dep=" + group + ":" + artifact));
        else cmd.addAll(List.of(path + ":dependencyInsight", "--dependency", group + ":" + artifact, "--configuration", "runtimeClasspath"));
        try {
            Process pr = new ProcessBuilder(cmd).redirectErrorStream(true).start();
            String out = new String(pr.getInputStream().readAllBytes(), StandardCharsets.UTF_8); pr.waitFor();
            Matcher u = Pattern.compile("(?m)^AGENT-UNRESOLVED (\\d+) (.+?)\\s*$").matcher(out);
            String lost = !u.find() ? null : u.group(1) + (u.group(1).equals("1") ? " entry (" : " entries (first: ") + u.group(2) + ") of that classpath cannot be resolved (not in the offline cache, or not in the repository)";
            // the first block of the artifact is headed "g:a:version (reason)"; the version is missing when nothing gives one
            Matcher m = Pattern.compile("(?m)^" + Pattern.quote(group + ":" + artifact) + "(?::([\\w.+-]*))?(?:[ \\t]*\\(([^)\\r\\n]*)\\))?([ \\t]+FAILED)?[ \\t]*\\r?$").matcher(out);
            if (m.find()) {
                // "g:a:version FAILED": the build asks for that version and cannot get it; it is not a resolved version
                if (m.group(3) != null) return new String[]{null, m.group(1) == null || m.group(1).isEmpty() ? "the build has no version for it that it can resolve (nothing manages it, or its BOM or platform cannot be read)"
                        : "the build asks for " + m.group(1) + " and cannot get it (not in the offline cache, or not in the repository)"};
                if (lost != null) return new String[]{null, m.group(1) + " is listed now, but " + lost + ", and the version may change with that"};
                Set<String> reasons = new LinkedHashSet<>(); if (m.group(2) != null) reasons.add(m.group(2));
                Matcher r = Pattern.compile("(?i)(by constraint|selected by rule|forced|conflict resolution|by ancestor|rejected)").matcher(out); while (r.find()) reasons.add(r.group(1).toLowerCase());
                return new String[]{m.group(1), String.join(", ", reasons)};
            }
            if (lost != null) return new String[]{null, "not listed on " + path + " runtimeClasspath, but " + lost + ", and what would come in below is in no report"};
            if (out.contains("No dependencies matching")) return new String[]{null, "not on " + path + " runtimeClasspath"};
            return new String[]{null, "could not parse dependencyInsight output (first line: " + out.lines().findFirst().orElse("") + ")"};
        } catch (Exception e) { return new String[]{null, "dependencyInsight failed: " + e.getMessage()}; }
    }

    // ---------- parent (via) mode ----------
    static void parentMode(String via, String[] ga, String fix, String resolved, int max, boolean smallestHop) {
        String[] pv = via.split(":"); if (pv.length < 3) { System.out.println("--via needs group:artifact:version"); return; }
        try { parentSearch(pv[0], pv[1], pv[2], ga, fix, resolved, max, smallestHop); }
        catch (RepoDown e) {
            System.out.printf("PARENT %s:%s %s: CANNOT READ THE REPOSITORY -> %s%n", pv[0], pv[1], pv[2], e.getMessage());
            System.out.println("  no parent release is proposed. Fix: REPO_URL=https://<mirror>/<repo> (the repository that proxies Maven Central), REPO_USER/REPO_TOKEN if it needs a login, or run from a network that can reach it.");
        }
    }
    static void parentSearch(String pg, String pa, String pcur, String[] ga, String fix, String resolved, int max, boolean smallestHop) {
        System.out.printf("PARENT %s:%s %s (direct dependency) ships %s: %s%n", pg, pa, pcur, ga[1], Optional.ofNullable(shippedVersion(pg, pa, pcur, ga[0], ga[1], 0, new HashSet<>())).orElse("not found within depth 2" + (lastError != null ? " (" + lastError + ")" : "")));
        if (resolved != null && compareVersions(resolved, fix) >= 0) { System.out.println("  VERDICT: already at or above the fix in the build; stale scan."); return; }
        lastError = null;                 // the message below is about this read only
        List<String> versions = availableVersions(pg, pa).stream().filter(v -> compareVersions(v, pcur) > 0 && !v.matches("(?i).*(SNAPSHOT|M\\d|RC\\d|alpha|beta).*")).sorted(BomFix::compareVersions).collect(Collectors.toList());
        if (versions.isEmpty()) { System.out.println("  no newer release of the parent" + (lastError != null ? " (" + lastError + ")" : "") + "; fallback: constraint on " + ga[0] + ":" + ga[1] + " >= " + fix + ", flagged as debt"); return; }
        Map<String, List<String>> lines = new LinkedHashMap<>();
        for (String v : versions) { String[] parts = v.split("\\."); lines.computeIfAbsent(parts[0] + "." + (parts.length > 1 ? parts[1] : "0"), k -> new ArrayList<>()).add(v); }
        String[] cur = pcur.split("\\."); Map<String, String> firstPerHop = new LinkedHashMap<>(); int checked = 0; boolean budgetHit = false;
        for (Map.Entry<String, List<String>> line : lines.entrySet()) {
            List<String> rel = line.getValue(); String newest = rel.get(rel.size() - 1); String hop = hop(cur, newest.split("\\."));
            if (firstPerHop.containsKey(hop)) continue;
            if (checked++ >= max) { budgetHit = true; break; }
            String shippedNewest = shippedVersion(pg, pa, newest, ga[0], ga[1], 0, new HashSet<>());
            if (shippedNewest == null || compareVersions(shippedNewest, fix) < 0) continue;
            String found = newest, sv = shippedNewest;
            for (String v : rel) { if (checked++ >= max) { budgetHit = true; break; } String x = shippedVersion(pg, pa, v, ga[0], ga[1], 0, new HashSet<>()); if (x != null && compareVersions(x, fix) >= 0) { found = v; sv = x; break; } }
            firstPerHop.put(hop, found + " (ships " + ga[1] + " " + sv + ")");
            if (firstPerHop.size() == (smallestHop ? 1 : 3)) break;
        }
        if (firstPerHop.isEmpty()) System.out.println("  no release of the parent ships " + ga[1] + " >= " + fix + (budgetHit ? " within " + max + " POM reads (rerun with --max " + max * 3 + ")" : "") + "; fallback: constraint on " + ga[0] + ":" + ga[1] + " >= " + fix + " next to the parent, flagged as debt until the parent catches up");
        for (Map.Entry<String, String> e : firstPerHop.entrySet())
            System.out.printf("  %-6s hop: bump %s:%s %s -> %s%s%n", e.getKey(), pg, pa, pcur, e.getValue(), e.getKey().equals("patch") ? "   <- proposed: fixes the child by alignment, no pin" : "   (needs a decision)");
    }
    /** version of g:a that parent pg:pa:pv ships, searching its direct dependencies and (depth 2) their dependencies; versions resolved through the POM hierarchy */
    static String shippedVersion(String pg, String pa, String pv, String g, String a, int depth, Set<String> seen) {
        if (depth > 2 || !seen.add(pg + ":" + pa + ":" + pv)) return null;
        Document d = pom(pg, pa, pv); if (d == null) return null;
        Map<String, String> props = properties(d, pg, pa, pv);
        List<Element> direct = directDeps(d);
        for (Element dep : direct) {
            if (text(dep, "groupId").equals(g) && text(dep, "artifactId").equals(a)) {
                String v = resolve(text(dep, "version"), props);
                if (v.isEmpty() || v.contains("$")) { String mv = managedVersion(pg, pa, pv, g, a, 0); if (mv != null) v = mv; }
                return v.isEmpty() ? null : v;
            }
        }
        for (Element dep : direct) {
            String scope = text(dep, "scope"); if (scope.equals("test") || scope.equals("provided") || "true".equals(text(dep, "optional"))) continue;
            String dg = resolve(text(dep, "groupId"), props), da = resolve(text(dep, "artifactId"), props), dv = resolve(text(dep, "version"), props);
            if (dv.isEmpty() || dv.contains("$")) { String mv = managedVersion(pg, pa, pv, dg, da, 0); if (mv == null) continue; dv = mv; }
            String r = shippedVersion(dg, da, dv, g, a, depth + 1, seen); if (r != null) return r;
        }
        Element parent = child(d.getDocumentElement(), "parent");
        if (parent != null && depth == 0) return shippedVersion(text(parent, "groupId"), text(parent, "artifactId"), text(parent, "version"), g, a, depth + 1, seen);
        return null;
    }
    static List<Element> directDeps(Document d) {
        List<Element> out = new ArrayList<>(); Element ds = child(d.getDocumentElement(), "dependencies"); if (ds == null) return out;
        NodeList ch = ds.getChildNodes(); for (int i = 0; i < ch.getLength(); i++) if (ch.item(i) instanceof Element && ch.item(i).getNodeName().equals("dependency")) out.add((Element) ch.item(i));
        return out;
    }

    // ---------- detection ----------
    static List<String> detectBoms() throws IOException {
        Set<String> out = new LinkedHashSet<>();
        List<Path> files;
        try (Stream<Path> s = Files.walk(Paths.get("."), 3)) {
            files = s.filter(p -> { String n = p.getFileName().toString(); return (n.equals("build.gradle") || n.equals("build.gradle.kts") || n.equals("pom.xml") || n.equals("libs.versions.toml")) && !p.toString().replace('\\', '/').contains("/build/"); }).collect(Collectors.toList());
        }
        String all = ""; String bootVersion = null; boolean dmPlugin = false;
        for (Path f : files) {
            String t = Files.readString(f); all += "\n" + t;
            Matcher m = Pattern.compile("(?:mavenBom|platform|enforcedPlatform)\\s*\\(?\\s*['\"]([\\w.-]+:[\\w.-]+:[\\w.+-]+)['\"]").matcher(t);
            while (m.find()) out.add(m.group(1));
            if (t.contains("io.spring.dependency-management") || t.contains("spring.dependency.management")) dmPlugin = true;
            Matcher bv = Pattern.compile("org\\.springframework\\.boot['\"]?\\)?[^0-9\\n]{0,40}version[ (=]*['\"]?(\\d+\\.\\d+\\.\\d+)").matcher(t);
            if (bv.find()) bootVersion = bv.group(1);
            Matcher cat = Pattern.compile("(?m)^spring-boot\\s*=\\s*['\"](\\d+\\.\\d+\\.\\d+)").matcher(t);
            if (cat.find()) bootVersion = cat.group(1);
            if (f.getFileName().toString().equals("pom.xml")) {
                Matcher par = Pattern.compile("<parent>\\s*<groupId>([^<]+)</groupId>\\s*<artifactId>([^<]+)</artifactId>\\s*<version>([^<]+)</version>", Pattern.DOTALL).matcher(t);
                if (par.find()) out.add(par.group(1) + ":" + par.group(2) + ":" + par.group(3));
                Matcher imp = Pattern.compile("<groupId>([^<]+)</groupId>\\s*<artifactId>([^<]+)</artifactId>\\s*<version>([^<$]+)</version>\\s*<type>pom</type>\\s*<scope>import</scope>", Pattern.DOTALL).matcher(t);
                while (imp.find()) out.add(imp.group(1) + ":" + imp.group(2) + ":" + imp.group(3));
            }
        }
        if (dmPlugin && bootVersion != null && out.stream().noneMatch(b -> b.contains("spring-boot-dependencies"))) out.add("org.springframework.boot:spring-boot-dependencies:" + bootVersion);
        return new ArrayList<>(out);
    }

    // ---------- repository access ----------
    static HttpRequest request(URI uri) {
        HttpRequest.Builder rb = HttpRequest.newBuilder(uri).timeout(java.time.Duration.ofSeconds(30)).GET();
        String u = System.getenv("REPO_USER"), t = System.getenv("REPO_TOKEN");
        if (t != null) rb.header("Authorization", "Basic " + Base64.getEncoder().encodeToString(((u == null ? "token" : u) + ":" + t).getBytes(StandardCharsets.UTF_8)));
        return rb.build();
    }
    /** The whole exchange gets 30 seconds. The limit on the request alone ends with the response headers on older JDKs,
     *  so a body that stalls would wait forever. */
    static HttpResponse<String> await(java.util.concurrent.CompletableFuture<HttpResponse<String>> f) throws Exception {
        try { return f.get(30, java.util.concurrent.TimeUnit.SECONDS); }
        catch (java.util.concurrent.ExecutionException e) { throw e.getCause() instanceof Exception ? (Exception) e.getCause() : e; }
        catch (java.util.concurrent.TimeoutException e) { f.cancel(true); throw new HttpTimeoutException("no complete response within 30 seconds"); }
    }
    static boolean isHtml(String body) { String b = body.stripLeading().toLowerCase(); return b.startsWith("<!doctype html") || b.startsWith("<html"); }
    /** One GET. Returns the body, or null with lastError set; failed[0] tells a repository failure (no connection, timeout,
     *  TLS, login, proxy, server error) from a plain "no such file" (404, a POM refused with 403, or a path that cannot be a URL). */
    static String get(String path, boolean[] failed) {
        failed[0] = false;
        URI uri;
        try { uri = URI.create(repo + "/" + path); } catch (IllegalArgumentException e) { lastError = e.getClass().getSimpleName() + ": " + e.getMessage() + " for " + repo + "/" + path; return null; }
        try {
            HttpRequest rq = request(uri);
            netRequests++;
            HttpResponse<String> r = await(http().sendAsync(rq, HttpResponse.BodyHandlers.ofString()));
            if (r.statusCode() != 200) {
                lastError = "HTTP " + r.statusCode() + " for " + repo + "/" + path;
                // 403 for one POM: that release is blocked by a repository policy. It is not a failure of the repository.
                if (r.statusCode() == 403 && path.endsWith(".pom")) { refused++; if (firstRefused == null) firstRefused = lastError; return null; }
                failed[0] = r.statusCode() != 404; return null;
            }
            String body = r.body();
            if (isHtml(body)) { lastError = "HTML page instead of XML from " + repo + "/" + path + " (login page or wrong REPO_URL?)"; failed[0] = true; return null; }
            if (path.endsWith(".pom")) pomsFromRepo++;
            return body;
        } catch (Exception e) {
            if (e instanceof InterruptedException) Thread.currentThread().interrupt();
            lastError = e.getClass().getSimpleName() + ": " + e.getMessage() + " for " + repo + "/" + path; failed[0] = true; return null;
        }
    }
    /** Body of a repository file, or null when the repository says it does not exist. A repository failure is retried once
     *  and then ends all repository access for this run. */
    static String fetch(String path) {
        if (repoDown != null) throw new RepoDown(repoDown);
        boolean[] failed = new boolean[1];
        String body = get(path, failed);
        if (failed[0]) { try { Thread.sleep(500); } catch (InterruptedException e) { Thread.currentThread().interrupt(); } body = get(path, failed); }
        if (failed[0]) { repoDown = lastError; throw new RepoDown(repoDown); }
        return body;
    }

    // ---------- copies on disk: what the build already downloaded, and what an earlier run fetched ----------
    /** Coordinates and path segments become directory names: letters, digits and . _ + - only, never a relative step,
     *  never a name Windows reserves or cannot create. Anything else is simply not looked up or stored. */
    static boolean safeName(String seg) {
        return seg.matches("[A-Za-z0-9_+-][A-Za-z0-9._+-]*") && !seg.endsWith(".") && !seg.matches("(?i)(con|prn|aux|nul|com[0-9]|lpt[0-9])(\\..*)?");
    }
    static Path cacheRoot;
    /** BOMFIX_CACHE_DIR, else <user home>/.cache/bomfix, else (no home folder, or it cannot be written) build/cve/pom-cache. */
    static Path cacheBase() {
        String dir = System.getenv("BOMFIX_CACHE_DIR");
        if (dir != null && !dir.trim().isEmpty()) return Paths.get(dir.trim());
        String home = System.getProperty("user.home", "");
        if (!home.isEmpty()) try {
            Path p = Paths.get(home, ".cache", "bomfix");
            Files.createDirectories(p);
            if (Files.isWritable(p)) return p;
        } catch (Exception e) { /* fall back to the project */ }
        return Paths.get("build", "cve", "pom-cache");
    }
    /** <cache folder>/<8 hex of the repository URL>/<repository path>; null when this path is not cached.
     *  Keyed by repository so that answers of a mirror and of Maven Central never mix. Snapshots change: never cached. */
    static Path cacheFile(String path) {
        if (LOCAL_OFF || path.contains("SNAPSHOT")) return null;
        try {
            if (cacheRoot == null) {
                StringBuilder hex = new StringBuilder();
                for (byte x : java.security.MessageDigest.getInstance("SHA-256").digest(repo.getBytes(StandardCharsets.UTF_8))) hex.append(String.format("%02x", x));
                cacheRoot = cacheBase().resolve(hex.substring(0, 8));
            }
            Path p = cacheRoot;
            for (String seg : path.split("/")) { if (!safeName(seg)) return null; p = p.resolve(seg); }
            return p;
        } catch (Exception e) { return null; }
    }
    static String readText(Path p) throws IOException { return new String(Files.readAllBytes(p), StandardCharsets.UTF_8); }
    /** Written under a temporary name and moved into place, so that an interrupted or parallel run never leaves half a file. */
    static void store(Path file, String body) {
        Path tmp = null;
        try {
            Files.createDirectories(file.getParent());
            tmp = Files.createTempFile(file.getParent(), "part", ".tmp");
            Files.write(tmp, body.getBytes(StandardCharsets.UTF_8));
            try { Files.move(tmp, file, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING); }
            catch (IOException e) { Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING); }
        } catch (Exception e) {       // the cache only saves time: a failed write changes no answer
            try { if (tmp != null) Files.deleteIfExists(tmp); } catch (IOException ignored) { }
        }
    }
    static Document parse(String xml) {
        try { DocumentBuilderFactory f = DocumentBuilderFactory.newInstance(); f.setNamespaceAware(false); f.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true); return f.newDocumentBuilder().parse(new java.io.ByteArrayInputStream(xml.getBytes(StandardCharsets.UTF_8))); } catch (Exception e) { return null; }
    }
    static Document parsePom(Path file) {
        try { Document d = parse(readText(file)); return d != null && "project".equals(d.getDocumentElement().getNodeName()) ? d : null; } catch (Exception e) { return null; }
    }
    /** The POM as the build tool downloaded it: Gradle's module cache (files-2.1/<group>/<artifact>/<version>/<hash>/),
     *  then the local Maven repository. That layout is internal to Gradle, so every miss or oddity just yields nothing. */
    static List<Path> localPoms(String g, String a, String v) {
        List<Path> out = new ArrayList<>();
        if (LOCAL_OFF || v.contains("SNAPSHOT") || !safeName(g) || !safeName(a) || !safeName(v)) return out;
        String file = a + "-" + v + ".pom", home = System.getProperty("user.home", "");
        try {
            String guh = System.getenv("GRADLE_USER_HOME");
            Path dir = (guh != null && !guh.isEmpty() ? Paths.get(guh) : Paths.get(home, ".gradle")).resolve(Paths.get("caches", "modules-2", "files-2.1", g, a, v));
            if (Files.isDirectory(dir)) try (DirectoryStream<Path> hashes = Files.newDirectoryStream(dir)) {
                for (Path h : hashes) { Path p = h.resolve(file); if (Files.isRegularFile(p)) out.add(p); }
            }
            Path p = Paths.get(home, ".m2", "repository").resolve(g.replace('.', '/')).resolve(a).resolve(v).resolve(file);
            if (Files.isRegularFile(p)) out.add(p);
        } catch (Exception e) { /* fall through to the cache and the repository */ }
        return out;
    }
    static Path cachedPom(String g, String a, String v) {
        Path cached = cacheFile(pomPath(g, a, v));
        return cached != null && !refresh && Files.isRegularFile(cached) ? cached : null;
    }
    static final long METADATA_MAX_AGE_MS = 24L * 60 * 60 * 1000;
    static List<String> availableVersions(String g, String a) {
        String path = g.replace('.', '/') + "/" + a + "/maven-metadata.xml", xml = null;
        Path cached = cacheFile(path);
        // the version list grows with every release: a copy older than a day is fetched again
        if (cached != null && !refresh) try { if (Files.isRegularFile(cached) && System.currentTimeMillis() - Files.getLastModifiedTime(cached).toMillis() < METADATA_MAX_AGE_MS) { xml = readText(cached); cacheHits++; } } catch (Exception e) { xml = null; }
        if (xml == null) {
            xml = fetch(path);
            if (xml != null && cached != null) { Document d = parse(xml); if (d != null && "metadata".equals(d.getDocumentElement().getNodeName())) store(cached, xml); }
        }
        if (xml == null) return List.of();
        List<String> out = new ArrayList<>(); Matcher m = Pattern.compile("<version>([^<]+)</version>").matcher(xml);
        while (m.find()) out.add(m.group(1));
        return out;
    }
    static String pomPath(String g, String a, String v) { return g.replace('.', '/') + "/" + a + "/" + v + "/" + a + "-" + v + ".pom"; }
    /** The POM from a copy on disk, or null: what the build downloaded first, then what an earlier run fetched. */
    static Document pomOnDisk(String g, String a, String v) {
        for (Path p : localPoms(g, a, v)) { Document d = parsePom(p); if (d != null) { localHits++; return d; } }
        Path cached = cachedPom(g, a, v);
        Document d = cached == null ? null : parsePom(cached);
        if (d != null) { cacheHits++; pomsFromRepo++; }
        return d;
    }
    static Document pomFromRepository(String g, String a, String v, String xml) {
        Document d = parse(xml);
        Path cached = cacheFile(pomPath(g, a, v));
        if (d != null && cached != null && "project".equals(d.getDocumentElement().getNodeName())) store(cached, xml);
        return d;
    }
    static Document pom(String g, String a, String v) {
        String key = g + ":" + a + ":" + v;
        if (POM_CACHE.containsKey(key)) return POM_CACHE.get(key);
        Document d = pomOnDisk(g, a, v);
        if (d == null) { String xml = fetch(pomPath(g, a, v)); if (xml != null) d = pomFromRepository(g, a, v, xml); }
        POM_CACHE.put(key, d); return d;
    }

    // ---------- managed version resolution ----------
    /** managed version of g:a in BOM bg:ba:bv, following parent and imported BOMs (depth <= 2) */
    static String managedVersion(String bg, String ba, String bv, String g, String a, int depth) {
        if (depth > 2) return null;           // checked before the read: a POM beyond the depth limit is never used
        Document d = pom(bg, ba, bv); if (d == null) return null;
        Map<String, String> props = properties(d, bg, ba, bv);
        for (Element dep : deps(d)) {
            if (text(dep, "groupId").equals(g) && text(dep, "artifactId").equals(a)) { String v = resolve(text(dep, "version"), props); if (!v.isEmpty()) return v; }
        }
        for (Element dep : deps(d)) {
            if ("import".equals(text(dep, "scope")) && "pom".equals(text(dep, "type"))) {
                String v = managedVersion(resolve(text(dep, "groupId"), props), resolve(text(dep, "artifactId"), props), resolve(text(dep, "version"), props), g, a, depth + 1);
                if (v != null) return v;
            }
        }
        Element parent = child(d.getDocumentElement(), "parent");
        if (parent != null) return managedVersion(text(parent, "groupId"), text(parent, "artifactId"), text(parent, "version"), g, a, depth + 1);
        return null;
    }
    /** property to override: the artifact's own version property when the BOM lists it directly, else the version
     *  property of the imported BOM that manages it (e.g. jackson-2-bom.version for jackson-databind under Spring Boot 4) */
    static String propertyFor(String bg, String ba, String bv, String g, String a) {
        Document d = pom(bg, ba, bv); if (d == null) return null;
        for (Element dep : deps(d)) if (text(dep, "groupId").equals(g) && text(dep, "artifactId").equals(a)) { Matcher m = Pattern.compile("\\$\\{([^}]+)\\}").matcher(text(dep, "version")); if (m.find()) return m.group(1); }
        Map<String, String> props = properties(d, bg, ba, bv);
        for (Element dep : deps(d)) {
            if (!"import".equals(text(dep, "scope"))) continue;
            String ig = resolve(text(dep, "groupId"), props), ia = resolve(text(dep, "artifactId"), props), iv = resolve(text(dep, "version"), props);
            if (managedVersion(ig, ia, iv, g, a, 1) != null) { Matcher m = Pattern.compile("\\$\\{([^}]+)\\}").matcher(text(dep, "version")); return (m.find() ? m.group(1) : ia + ".version") + " (version of the imported " + ia + ")"; }
        }
        Element parent = child(d.getDocumentElement(), "parent");
        if (parent != null) return propertyFor(text(parent, "groupId"), text(parent, "artifactId"), text(parent, "version"), g, a);
        return null;
    }
    /** all managed g:a -> version (direct entries only; enough for collateral counts) */
    static Map<String, String> managedMap(String bg, String ba, String bv) {
        Map<String, String> out = new TreeMap<>(); Document d = pom(bg, ba, bv); if (d == null) return out;
        Map<String, String> props = properties(d, bg, ba, bv);
        for (Element dep : deps(d)) if (!"import".equals(text(dep, "scope"))) out.put(text(dep, "groupId") + ":" + text(dep, "artifactId"), resolve(text(dep, "version"), props));
        return out;
    }
    static Map<String, String> properties(Document d, String bg, String ba, String bv) {
        Map<String, String> p = new HashMap<>();
        Element parent = child(d.getDocumentElement(), "parent");
        if (parent != null) { Document pd = pom(text(parent, "groupId"), text(parent, "artifactId"), text(parent, "version")); if (pd != null) p.putAll(properties(pd, "", "", "")); }
        Element props = child(d.getDocumentElement(), "properties");
        if (props != null) { NodeList ch = props.getChildNodes(); for (int i = 0; i < ch.getLength(); i++) if (ch.item(i) instanceof Element) p.put(ch.item(i).getNodeName(), ch.item(i).getTextContent().trim()); }
        p.put("project.version", bv);
        return p;
    }
    static List<Element> deps(Document d) {
        List<Element> out = new ArrayList<>(); Element dm = child(d.getDocumentElement(), "dependencyManagement"); if (dm == null) return out;
        Element ds = child(dm, "dependencies"); if (ds == null) return out;
        NodeList ch = ds.getChildNodes(); for (int i = 0; i < ch.getLength(); i++) if (ch.item(i) instanceof Element && ch.item(i).getNodeName().equals("dependency")) out.add((Element) ch.item(i));
        return out;
    }
    static Element child(Element e, String name) { NodeList ch = e.getChildNodes(); for (int i = 0; i < ch.getLength(); i++) if (ch.item(i) instanceof Element && ch.item(i).getNodeName().equals(name)) return (Element) ch.item(i); return null; }
    static String text(Element e, String name) { Element c = child(e, name); return c == null ? "" : c.getTextContent().trim(); }
    static String resolve(String v, Map<String, String> props) { for (int i = 0; i < 5 && v.contains("${"); i++) { Matcher m = Pattern.compile("\\$\\{([^}]+)\\}").matcher(v); StringBuffer sb = new StringBuffer(); while (m.find()) m.appendReplacement(sb, Matcher.quoteReplacement(props.getOrDefault(m.group(1), m.group()))); m.appendTail(sb); v = sb.toString(); } return v; }

    static String hop(String[] cur, String[] cand) { if (!cur[0].equals(cand[0])) return "major"; if (cur.length > 1 && cand.length > 1 && !cur[1].equals(cand[1])) return "minor"; return "patch"; }
    static int compareVersions(String a, String b) {
        String[] x = a.split("[.-]"), y = b.split("[.-]");
        for (int i = 0; i < Math.max(x.length, y.length); i++) {
            String p = i < x.length ? x[i] : "0", q = i < y.length ? y[i] : "0"; int c;
            try { c = Integer.compare(Integer.parseInt(p), Integer.parseInt(q)); } catch (NumberFormatException e) { c = p.compareTo(q); }
            if (c != 0) return c;
        }
        return 0;
    }
}
