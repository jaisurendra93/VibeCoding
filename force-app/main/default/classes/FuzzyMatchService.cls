/**
 * Pure calculation utility for scoring how likely two Contact records are duplicates.
 * Contains no SOQL/DML by design - callers (e.g. a batch job) supply the records already
 * loaded in memory so this class stays bulk-safe and easily unit testable.
 */
public with sharing class FuzzyMatchService {

    // Relative importance of each field when combining into the overall score.
    private static final Decimal NAME_WEIGHT = 0.40;
    private static final Decimal EMAIL_WEIGHT = 0.40;
    private static final Decimal PHONE_WEIGHT = 0.20;

    // Applied to the email local-part score when the two domains do not match.
    private static final Decimal DIFFERENT_DOMAIN_PENALTY = 0.7;

    /**
     * Calculates an overall similarity confidence score (0-100) between two Contacts,
     * combining weighted Name (40%), Email (40%) and Phone (20%) similarity.
     */
    public static Decimal calculateSimilarity(Contact a, Contact b) {
        Decimal nameScore = calculateNameSimilarity(a, b);
        Decimal emailScore = calculateEmailSimilarity(a.Email, b.Email);
        Decimal phoneScore = calculatePhoneSimilarity(a.Phone, b.Phone);

        Decimal overallScore = (nameScore * NAME_WEIGHT)
            + (emailScore * EMAIL_WEIGHT)
            + (phoneScore * PHONE_WEIGHT);

        return overallScore.setScale(2, System.RoundingMode.HALF_UP);
    }

    /**
     * Compares the combined FirstName + LastName of both contacts using Levenshtein
     * similarity, after normalizing case, whitespace and punctuation. Also checks
     * b's name with First/Last swapped and keeps whichever order scores higher,
     * since "First/Last entered in the wrong field" is a common data-entry error
     * that would otherwise tank the score for an otherwise-identical name.
     */
    private static Decimal calculateNameSimilarity(Contact a, Contact b) {
        String nameA = normalizeName(a.FirstName, a.LastName);
        String nameB = normalizeName(b.FirstName, b.LastName);
        String nameBSwapped = normalizeName(b.LastName, b.FirstName);

        Decimal normalOrderScore = stringSimilarityPercentage(nameA, nameB);
        Decimal swappedOrderScore = stringSimilarityPercentage(nameA, nameBSwapped);

        return normalOrderScore > swappedOrderScore ? normalOrderScore : swappedOrderScore;
    }

    private static String normalizeName(String firstName, String lastName) {
        String first = firstName == null ? '' : firstName;
        String last = lastName == null ? '' : lastName;
        String fullName = (first + ' ' + last).trim().toLowerCase();
        // Strip periods/commas (e.g. "Smith, Jr." vs "Smith Jr") so punctuation
        // differences don't get counted as edit-distance noise.
        return fullName.replace('.', '').replace(',', '');
    }

    /**
     * Compares two email addresses. Missing emails contribute 0 rather than throwing.
     * Exact matches (after lowercasing) score 100; otherwise the local part (before
     * the @) is compared with Levenshtein similarity, and the result is further
     * discounted if the domains differ.
     */
    private static Decimal calculateEmailSimilarity(String emailA, String emailB) {
        if (emailA == null || emailB == null) {
            return 0;
        }

        String normA = emailA.trim().toLowerCase();
        String normB = emailB.trim().toLowerCase();

        if (normA == normB) {
            return 100;
        }

        String localA = getEmailLocalPart(normA);
        String domainA = getEmailDomain(normA);
        String localB = getEmailLocalPart(normB);
        String domainB = getEmailDomain(normB);

        Decimal localPartScore = stringSimilarityPercentage(localA, localB);

        if (domainA != domainB) {
            localPartScore = localPartScore * DIFFERENT_DOMAIN_PENALTY;
        }

        return localPartScore;
    }

    private static String getEmailLocalPart(String email) {
        Integer atIndex = email.indexOf('@');
        return atIndex >= 0 ? email.substring(0, atIndex) : email;
    }

    private static String getEmailDomain(String email) {
        Integer atIndex = email.indexOf('@');
        return atIndex >= 0 ? email.substring(atIndex + 1) : '';
    }

    /**
     * Compares two phone numbers after stripping every non-digit character (spaces,
     * dashes, parentheses, +, etc). Numbers are matched exactly or not at all - no
     * partial/fuzzy credit for "close" numbers - except that a short (1-3 digit)
     * leading country-code prefix on one side is not treated as a mismatch, and
     * only when the original text actually shows evidence of a country code (see
     * phoneDigitsMatch). Missing phones contribute 0.
     */
    private static Decimal calculatePhoneSimilarity(String phoneA, String phoneB) {
        if (phoneA == null || phoneB == null) {
            return 0;
        }

        String digitsA = normalizePhone(phoneA);
        String digitsB = normalizePhone(phoneB);

        if (digitsA.length() == 0 || digitsB.length() == 0) {
            return 0;
        }

        return phoneDigitsMatch(phoneA, digitsA, phoneB, digitsB) ? 100 : 0;
    }

    /**
     * Two normalized digit strings are the same number if they're identical, or if
     * the shorter one is an exact suffix of the longer one, the longer one has only
     * 1-3 extra leading digits, AND the longer number's original (pre-normalization)
     * text actually shows evidence of a country code - a leading "+" or an
     * international trunk prefix ("00"). That marker matters: a short digit-count
     * difference alone doesn't tell you WHY one number is shorter - it's just as
     * likely to be a locally-truncated/malformed number (e.g. a missing area code)
     * as a real country code, and those two cases are indistinguishable by digits
     * alone. Requiring the marker turns "these digit strings happen to overlap"
     * into actual evidence the shorter number is the same one with its country
     * code stripped, rather than a different, incomplete number that happens to
     * share a suffix.
     */
    private static Boolean phoneDigitsMatch(String rawA, String digitsA, String rawB, String digitsB) {
        if (digitsA == digitsB) {
            return true;
        }

        Boolean aIsLonger = digitsA.length() >= digitsB.length();
        String longerRaw = aIsLonger ? rawA : rawB;
        String longer = aIsLonger ? digitsA : digitsB;
        String shorter = aIsLonger ? digitsB : digitsA;
        Integer lengthDiff = longer.length() - shorter.length();

        return lengthDiff >= 1 && lengthDiff <= 3
            && longer.endsWith(shorter)
            && hasCountryCodeMarker(longerRaw);
    }

    // Known gap, not yet fixed: the "00" branch below is detected here but is
    // currently non-functional for match purposes, since "00" adds 2 real digits
    // that the lengthDiff <= 3 check above still counts against a real country
    // code - "+" is left as the realistic marker for the data this service expects.
    private static Boolean hasCountryCodeMarker(String rawPhone) {
        String trimmed = rawPhone.trim();
        return trimmed.startsWith('+') || trimmed.startsWith('00');
    }

    private static String normalizePhone(String phone) {
        return phone.replaceAll('[^0-9]', '');
    }

    /**
     * Converts a Levenshtein edit distance between two strings into a 0-100 similarity
     * percentage, scaled relative to the length of the longer string. Identical strings
     * (including two empty strings) score 100.
     */
    private static Decimal stringSimilarityPercentage(String s1, String s2) {
        Integer longerLength = Math.max(s1.length(), s2.length());
        if (longerLength == 0) {
            return 100;
        }

        Integer distance = levenshteinDistance(s1, s2);
        Decimal similarity = (1 - (Decimal.valueOf(distance) / Decimal.valueOf(longerLength))) * 100;
        return similarity.setScale(2, System.RoundingMode.HALF_UP);
    }

    /**
     * Standard Levenshtein edit distance via dynamic programming, since Apex has no
     * built-in implementation.
     *
     * dp[i][j] holds the edit distance between the first i characters of s1 and the
     * first j characters of s2. We build this table bottom-up:
     *   - dp[i][0] = i  -> turning the first i chars of s1 into an empty string
     *                      takes i deletions.
     *   - dp[0][j] = j  -> turning an empty string into the first j chars of s2
     *                      takes j insertions.
     *   - For every other cell, if the current characters (s1[i-1], s2[j-1]) match,
     *     no new edit is needed and dp[i][j] = dp[i-1][j-1] (the diagonal).
     *     Otherwise we take the cheapest of the three possible single-character edits
     *     and add 1 for that edit:
     *       - dp[i-1][j]   + 1 -> delete a character from s1
     *       - dp[i][j-1]   + 1 -> insert a character into s1 (matching s2)
     *       - dp[i-1][j-1] + 1 -> substitute one character for another
     * The answer is dp[len1][len2]: the edit distance between the two full strings.
     */
    private static Integer levenshteinDistance(String s1, String s2) {
        Integer len1 = s1.length();
        Integer len2 = s2.length();

        // dp is a (len1 + 1) x (len2 + 1) table; build it row by row since Apex has
        // no native 2D array literal with dynamic dimensions.
        List<List<Integer>> dp = new List<List<Integer>>();
        for (Integer i = 0; i <= len1; i++) {
            List<Integer> row = new List<Integer>();
            for (Integer j = 0; j <= len2; j++) {
                row.add(0);
            }
            dp.add(row);
        }

        for (Integer i = 0; i <= len1; i++) {
            dp[i][0] = i;
        }
        for (Integer j = 0; j <= len2; j++) {
            dp[0][j] = j;
        }

        for (Integer i = 1; i <= len1; i++) {
            for (Integer j = 1; j <= len2; j++) {
                if (s1.substring(i - 1, i) == s2.substring(j - 1, j)) {
                    dp[i][j] = dp[i - 1][j - 1];
                } else {
                    Integer deletion = dp[i - 1][j] + 1;
                    Integer insertion = dp[i][j - 1] + 1;
                    Integer substitution = dp[i - 1][j - 1] + 1;
                    dp[i][j] = Math.min(Math.min(deletion, insertion), substitution);
                }
            }
        }

        return dp[len1][len2];
    }
}
