/**
 * Read-side controller for the duplicate-contact review LWC. Kept separate from
 * ContactMergeService (which handles the write/mutation actions) so the cacheable
 * read path and the merge/dismiss actions have distinct, independently-cacheable
 * @AuraEnabled surfaces.
 */
public with sharing class DuplicateReviewController {

    @AuraEnabled(cacheable = true)
    public static List<PendingMatch> getPendingMatches() {
        List<PendingMatch> pendingMatches = new List<PendingMatch>();

        for (Duplicate_Match__c match : [
            SELECT Id, Similarity_Score__c,
                   Contact_A__c, Contact_A__r.Name, Contact_A__r.Email, Contact_A__r.Phone,
                   Contact_B__c, Contact_B__r.Name, Contact_B__r.Email, Contact_B__r.Phone
            FROM Duplicate_Match__c
            WHERE Status__c = 'Pending'
            ORDER BY Similarity_Score__c DESC
        ]) {
            pendingMatches.add(new PendingMatch(match));
        }

        return pendingMatches;
    }

    public class PendingMatch {
        @AuraEnabled public Id matchId;
        @AuraEnabled public Id contactAId;
        @AuraEnabled public String contactAName;
        @AuraEnabled public String contactAEmail;
        @AuraEnabled public String contactAPhone;
        @AuraEnabled public Id contactBId;
        @AuraEnabled public String contactBName;
        @AuraEnabled public String contactBEmail;
        @AuraEnabled public String contactBPhone;
        @AuraEnabled public Decimal similarityScore;

        public PendingMatch(Duplicate_Match__c match) {
            this.matchId = match.Id;
            this.contactAId = match.Contact_A__c;
            this.contactAName = match.Contact_A__r.Name;
            this.contactAEmail = match.Contact_A__r.Email;
            this.contactAPhone = match.Contact_A__r.Phone;
            this.contactBId = match.Contact_B__c;
            this.contactBName = match.Contact_B__r.Name;
            this.contactBEmail = match.Contact_B__r.Email;
            this.contactBPhone = match.Contact_B__r.Phone;
            this.similarityScore = match.Similarity_Score__c;
        }
    }
}
