/**
 * Wraps Database.merge() for the duplicate-contact review UI, so a merge action
 * always returns a clear success/failure result instead of an uncaught exception,
 * and keeps the corresponding Duplicate_Match__c record's status in sync.
 *
 * Declared "with sharing" (unlike DuplicateContactFinderBatch's deliberate system
 * context) because this runs on behalf of a specific user clicking a button in the
 * UI - if they can't see/edit a Contact per sharing rules, they shouldn't be able
 * to merge it through this path either.
 */
public with sharing class ContactMergeService {

    private static final String STATUS_MERGED = 'Merged';
    private static final String STATUS_DISMISSED = 'Dismissed';

    public class MergeResult {
        @AuraEnabled public Boolean isSuccess;
        @AuraEnabled public String errorMessage;

        public MergeResult(Boolean isSuccess, String errorMessage) {
            this.isSuccess = isSuccess;
            this.errorMessage = errorMessage;
        }
    }

    @AuraEnabled
    public static MergeResult mergeContacts(Id masterContactId, Id duplicateContactId, Id matchRecordId) {
        if (masterContactId == null || duplicateContactId == null || matchRecordId == null) {
            return new MergeResult(false, 'Master Contact, duplicate Contact, and match record Ids are all required.');
        }

        if (masterContactId == duplicateContactId) {
            return new MergeResult(false, 'Cannot merge a Contact with itself - the master and duplicate Ids are the same.');
        }

        // Re-check both Contacts still exist - the Duplicate_Match__c record may be
        // stale (created before either Contact was deleted or already merged
        // elsewhere), so their existence can't be assumed from the record alone.
        Map<Id, Contact> contactsById = new Map<Id, Contact>([
            SELECT Id
            FROM Contact
            WHERE Id IN (:masterContactId, :duplicateContactId)
        ]);

        if (!contactsById.containsKey(masterContactId)) {
            return new MergeResult(false, 'The master Contact no longer exists - it may have already been deleted or merged.');
        }
        if (!contactsById.containsKey(duplicateContactId)) {
            return new MergeResult(false, 'The duplicate Contact no longer exists - it may have already been deleted or merged.');
        }

        try {
            Database.merge(contactsById.get(masterContactId), duplicateContactId);
        } catch (DmlException dmlEx) {
            return new MergeResult(false, dmlEx.getMessage());
        } catch (Exception ex) {
            return new MergeResult(false, ex.getMessage());
        }

        try {
            update new Duplicate_Match__c(
                Id = matchRecordId,
                Status__c = STATUS_MERGED,
                Reviewed_By__c = UserInfo.getUserId(),
                Reviewed_Date__c = System.now()
            );
        } catch (Exception ex) {
            // The merge itself already succeeded at this point - reporting isSuccess
            // = false here would be misleading and could prompt a retry that fails
            // differently (e.g. on the missing-duplicate check, since it's now
            // merged away). Surface the follow-up problem without claiming the
            // merge didn't happen.
            return new MergeResult(true, 'Contacts were merged, but updating the match record status failed: ' + ex.getMessage());
        }

        return new MergeResult(true, null);
    }

    @AuraEnabled
    public static Boolean dismissMatch(Id matchRecordId) {
        try {
            update new Duplicate_Match__c(
                Id = matchRecordId,
                Status__c = STATUS_DISMISSED,
                Reviewed_By__c = UserInfo.getUserId(),
                Reviewed_Date__c = System.now()
            );
            return true;
        } catch (Exception ex) {
            return false;
        }
    }
}
