/**
 * Batch job that scans Contacts for likely duplicates using FuzzyMatchService and
 * records any pair scoring 60 or higher as a Duplicate_Match__c record for review.
 *
 * Pairwise comparison happens only within each batch's scope, not against the
 * entire Contact table - comparing every contact against every other contact in
 * the org would need a different architecture (e.g. pre-bucketing candidates by a
 * cheap key like email domain or last name before the expensive comparison). This
 * is a documented trade-off for this version, not an oversight.
 *
 * Invoke with a smaller-than-default batch size, e.g.:
 *   Database.executeBatch(new DuplicateContactFinderBatch(), 50);
 * Comparisons within a batch scope are O(n^2): a batch size of 200 does ~19,900
 * pairwise comparisons per execute() call, while 50 does ~1,225 - batch size has
 * a quadratic, not linear, effect on the work done per transaction, so the default
 * batch size of 200 is likely to run into CPU time limits well before 50 would.
 *
 * Runs without an explicit sharing declaration (system context): a data-quality
 * scan like this needs to compare every Contact regardless of the running user's
 * record-level sharing visibility, so "with sharing" would risk silently skipping
 * comparisons involving Contacts the running user can't otherwise see.
 */
public class DuplicateContactFinderBatch implements Database.Batchable<sObject> {

    private static final Decimal MATCH_THRESHOLD = 60;
    private static final String STATUS_PENDING = 'Pending';
    private static final String STATUS_MERGED = 'Merged';

    public Database.QueryLocator start(Database.BatchableContext bc) {
        return Database.getQueryLocator([
            SELECT Id, FirstName, LastName, Email, Phone
            FROM Contact
            WHERE LastName != null
        ]);
    }

    public void execute(Database.BatchableContext bc, List<Contact> scope) {
        List<CandidateMatch> candidates = findCandidateMatches(scope);
        if (candidates.isEmpty()) {
            return;
        }

        Set<String> existingPairKeys = getExistingPairKeys(candidates);

        List<Duplicate_Match__c> matchesToInsert = new List<Duplicate_Match__c>();
        for (CandidateMatch candidate : candidates) {
            if (!existingPairKeys.contains(candidate.pairKey())) {
                matchesToInsert.add(candidate.toDuplicateMatch());
            }
        }

        insertMatches(matchesToInsert);
    }

    public void finish(Database.BatchableContext bc) {
        Integer pendingCount = [
            SELECT COUNT()
            FROM Duplicate_Match__c
            WHERE Status__c = :STATUS_PENDING
        ];
        System.debug('DuplicateContactFinderBatch finished. Pending Duplicate_Match__c records: ' + pendingCount);
    }

    /**
     * Compares every contact in scope against every other contact in scope exactly
     * once (i < j, so A-vs-B and B-vs-A aren't both checked and a contact is never
     * compared against itself), keeping only pairs that score at or above the
     * match threshold. No SOQL/DML in here - this loop only calls the pure
     * in-memory FuzzyMatchService.calculateSimilarity.
     */
    private List<CandidateMatch> findCandidateMatches(List<Contact> scope) {
        List<CandidateMatch> candidates = new List<CandidateMatch>();

        for (Integer i = 0; i < scope.size(); i++) {
            for (Integer j = i + 1; j < scope.size(); j++) {
                Decimal score = FuzzyMatchService.calculateSimilarity(scope[i], scope[j]);
                if (score >= MATCH_THRESHOLD) {
                    candidates.add(new CandidateMatch(scope[i].Id, scope[j].Id, score));
                }
            }
        }

        return candidates;
    }

    /**
     * Bulk-checks for pre-existing Duplicate_Match__c records covering any of this
     * batch's candidate pairs, in either Contact_A__c/Contact_B__c order, so a pair
     * already marked Pending or Merged isn't re-inserted. One query for the whole
     * scope, not one per pair.
     */
    private Set<String> getExistingPairKeys(List<CandidateMatch> candidates) {
        Set<Id> candidateContactIds = new Set<Id>();
        for (CandidateMatch candidate : candidates) {
            candidateContactIds.add(candidate.contactAId);
            candidateContactIds.add(candidate.contactBId);
        }

        Set<String> existingPairKeys = new Set<String>();
        for (Duplicate_Match__c existingMatch : [
            SELECT Contact_A__c, Contact_B__c
            FROM Duplicate_Match__c
            WHERE (Contact_A__c IN :candidateContactIds OR Contact_B__c IN :candidateContactIds)
            AND Status__c IN (:STATUS_PENDING, :STATUS_MERGED)
        ]) {
            existingPairKeys.add(buildPairKey(existingMatch.Contact_A__c, existingMatch.Contact_B__c));
        }

        return existingPairKeys;
    }

    // Canonical key independent of A/B order, so (X, Y) and (Y, X) collide.
    // Apex only allows static methods on top-level types, so this lives here
    // rather than on the private inner CandidateMatch class.
    private static String buildPairKey(Id idA, Id idB) {
        String strA = String.valueOf(idA);
        String strB = String.valueOf(idB);
        return strA < strB ? (strA + '_' + strB) : (strB + '_' + strA);
    }

    /**
     * Inserts all new matches for this batch in one bulk DML call. allOrNone=false
     * so one bad record (e.g. a validation failure) doesn't roll back every match
     * found in this batch - failures are logged, not thrown.
     */
    private void insertMatches(List<Duplicate_Match__c> matchesToInsert) {
        if (matchesToInsert.isEmpty()) {
            return;
        }

        List<Database.SaveResult> saveResults = Database.insert(matchesToInsert, false);
        for (Integer i = 0; i < saveResults.size(); i++) {
            if (!saveResults[i].isSuccess()) {
                for (Database.Error saveError : saveResults[i].getErrors()) {
                    System.debug(LoggingLevel.ERROR, 'Failed to insert Duplicate_Match__c for pair ('
                        + matchesToInsert[i].Contact_A__c + ', ' + matchesToInsert[i].Contact_B__c + '): '
                        + saveError.getStatusCode() + ' - ' + saveError.getMessage());
                }
            }
        }
    }

    /**
     * Holds one candidate duplicate pair and its similarity score between the
     * moment it's found and the moment it's either skipped (already exists) or
     * turned into a Duplicate_Match__c record.
     */
    private class CandidateMatch {
        Id contactAId;
        Id contactBId;
        Decimal score;

        CandidateMatch(Id contactAId, Id contactBId, Decimal score) {
            this.contactAId = contactAId;
            this.contactBId = contactBId;
            this.score = score;
        }

        String pairKey() {
            return buildPairKey(contactAId, contactBId);
        }

        Duplicate_Match__c toDuplicateMatch() {
            return new Duplicate_Match__c(
                Contact_A__c = contactAId,
                Contact_B__c = contactBId,
                Similarity_Score__c = score,
                Status__c = STATUS_PENDING
            );
        }
    }
}
