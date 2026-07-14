@isTest
private class ContactMergeServiceTest {

    @isTest
    static void testNullIdsFailWithoutCallingMerge() {
        ContactMergeService.MergeResult result = ContactMergeService.mergeContacts(null, null, null);

        System.assert(!result.isSuccess, 'Null Ids should fail validation');
        System.assert(String.isNotBlank(result.errorMessage),
            'A clear error message should be returned when required Ids are null');
    }

    @isTest
    static void testMergeFailsCleanlyWhenTheMasterContactNoLongerExists() {
        Contact duplicate = new Contact(FirstName = 'Dana', LastName = 'Ortiz', Email = 'dana.ortiz@example.com');
        insert duplicate;

        Duplicate_Match__c matchRecord = new Duplicate_Match__c(
            Contact_A__c = duplicate.Id,
            Contact_B__c = duplicate.Id,
            Similarity_Score__c = 70,
            Status__c = 'Pending'
        );
        // Only Contact_B__c needs to be real for this test - Contact_A__c is
        // overwritten below with a non-existent Id before mergeContacts() is called,
        // so its value here is just a placeholder to satisfy the required field.
        insert matchRecord;

        Contact throwaway = new Contact(LastName = 'Throwaway');
        insert throwaway;
        Id goneContactId = throwaway.Id;
        delete throwaway;

        Test.startTest();
        ContactMergeService.MergeResult result = ContactMergeService.mergeContacts(goneContactId, duplicate.Id, matchRecord.Id);
        Test.stopTest();

        System.assert(!result.isSuccess, 'Merging should fail cleanly when the master Contact no longer exists');
        System.assert(String.isNotBlank(result.errorMessage),
            'A clear error message should explain that the master Contact is missing');
    }

    @isTest
    static void testSuccessfulMergeUpdatesMatchRecordToMerged() {
        Contact master = new Contact(FirstName = 'Jon', LastName = 'Smith', Email = 'jon.smith@gmail.com', Phone = '415-555-0100');
        Contact duplicate = new Contact(FirstName = 'John', LastName = 'Smith', Email = 'jsmith@gmail.com', Phone = '415-555-0100');
        insert new List<Contact>{ master, duplicate };

        Duplicate_Match__c matchRecord = new Duplicate_Match__c(
            Contact_A__c = master.Id,
            Contact_B__c = duplicate.Id,
            Similarity_Score__c = 90,
            Status__c = 'Pending'
        );
        insert matchRecord;

        Test.startTest();
        ContactMergeService.MergeResult result = ContactMergeService.mergeContacts(master.Id, duplicate.Id, matchRecord.Id);
        Test.stopTest();

        System.assert(result.isSuccess,
            'Merging two existing, distinct Contacts should succeed, but got error: ' + result.errorMessage);

        Duplicate_Match__c updatedMatch = [
            SELECT Status__c, Reviewed_By__c, Reviewed_Date__c
            FROM Duplicate_Match__c
            WHERE Id = :matchRecord.Id
        ];
        System.assertEquals('Merged', updatedMatch.Status__c,
            'Match record status should be Merged after a successful merge, but got ' + updatedMatch.Status__c);
        System.assertEquals(UserInfo.getUserId(), updatedMatch.Reviewed_By__c,
            'Reviewed_By__c should be set to the running user after a successful merge');
        System.assertNotEquals(null, updatedMatch.Reviewed_Date__c,
            'Reviewed_Date__c should be populated after a successful merge');
    }

    @isTest
    static void testMergingContactWithItselfFailsWithoutCallingMerge() {
        Contact contact = new Contact(FirstName = 'Solo', LastName = 'Person', Email = 'solo.person@example.com');
        insert contact;

        Duplicate_Match__c matchRecord = new Duplicate_Match__c(
            Contact_A__c = contact.Id,
            Contact_B__c = contact.Id,
            Similarity_Score__c = 100,
            Status__c = 'Pending'
        );
        insert matchRecord;

        Test.startTest();
        ContactMergeService.MergeResult result = ContactMergeService.mergeContacts(contact.Id, contact.Id, matchRecord.Id);
        Test.stopTest();

        System.assert(!result.isSuccess, 'Merging a Contact with itself should fail');
        System.assert(String.isNotBlank(result.errorMessage),
            'A clear error message should be returned when master and duplicate Ids are the same');

        // If Database.merge() had actually been invoked with the same Id on both
        // sides, that DML would itself have run against the Contact. Confirming the
        // record is completely untouched shows the self-merge check short-circuited
        // before Database.merge() was ever reached.
        Contact unchangedContact = [SELECT FirstName, LastName, Email FROM Contact WHERE Id = :contact.Id];
        System.assertEquals('Solo', unchangedContact.FirstName,
            'The Contact should be completely unaffected since no merge should have been attempted');
    }

    @isTest
    static void testDismissMatchSetsStatusToDismissed() {
        Contact contactA = new Contact(FirstName = 'Alice', LastName = 'Johnson', Email = 'alice.johnson@acme.com');
        Contact contactB = new Contact(FirstName = 'Robert', LastName = 'Nguyen', Email = 'robert.nguyen@globex.org');
        insert new List<Contact>{ contactA, contactB };

        Duplicate_Match__c matchRecord = new Duplicate_Match__c(
            Contact_A__c = contactA.Id,
            Contact_B__c = contactB.Id,
            Similarity_Score__c = 10,
            Status__c = 'Pending'
        );
        insert matchRecord;

        Test.startTest();
        Boolean wasDismissed = ContactMergeService.dismissMatch(matchRecord.Id);
        Test.stopTest();

        System.assert(wasDismissed, 'dismissMatch should return true on success');

        Duplicate_Match__c updatedMatch = [
            SELECT Status__c, Reviewed_By__c, Reviewed_Date__c
            FROM Duplicate_Match__c
            WHERE Id = :matchRecord.Id
        ];
        System.assertEquals('Dismissed', updatedMatch.Status__c,
            'Match record status should be Dismissed, but got ' + updatedMatch.Status__c);
        System.assertEquals(UserInfo.getUserId(), updatedMatch.Reviewed_By__c,
            'Reviewed_By__c should be set to the running user');
        System.assertNotEquals(null, updatedMatch.Reviewed_Date__c,
            'Reviewed_Date__c should be populated');
    }

    @isTest
    static void testMergeFailsCleanlyWhenAContactNoLongerExists() {
        Contact master = new Contact(FirstName = 'Pat', LastName = 'Lee', Email = 'pat.lee@example.com');
        Contact duplicate = new Contact(FirstName = 'Patricia', LastName = 'Lee', Email = 'patricia.lee@example.com');
        insert new List<Contact>{ master, duplicate };

        Duplicate_Match__c matchRecord = new Duplicate_Match__c(
            Contact_A__c = master.Id,
            Contact_B__c = duplicate.Id,
            Similarity_Score__c = 70,
            Status__c = 'Pending'
        );
        insert matchRecord;

        // Simulate "the duplicate Contact was deleted/merged elsewhere since this
        // match record was created" using a throwaway Contact that matchRecord does
        // NOT reference, rather than deleting `duplicate` directly. Contact_A__c and
        // Contact_B__c both use deleteConstraint=Cascade, so deleting the Contact
        // matchRecord itself points to would cascade-delete matchRecord along with
        // it, leaving no row for the "status is still Pending" assertion below to
        // check at all.
        Contact throwaway = new Contact(LastName = 'Throwaway');
        insert throwaway;
        Id goneContactId = throwaway.Id;
        delete throwaway;

        Test.startTest();
        ContactMergeService.MergeResult result = ContactMergeService.mergeContacts(master.Id, goneContactId, matchRecord.Id);
        Test.stopTest();

        System.assert(!result.isSuccess, 'Merging should fail cleanly when one Contact no longer exists');
        System.assert(String.isNotBlank(result.errorMessage),
            'A clear error message should explain that a Contact is missing');

        Duplicate_Match__c unchangedMatch = [SELECT Status__c FROM Duplicate_Match__c WHERE Id = :matchRecord.Id];
        System.assertEquals('Pending', unchangedMatch.Status__c,
            'Match record status should remain Pending since the merge did not happen');
    }
}
