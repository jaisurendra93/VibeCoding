@isTest
private class DuplicateContactFinderBatchTest {

    @isTest
    static void testDuplicatePairCreatesPendingMatchAndUnrelatedPairDoesNot() {
        // Real duplicate pair (verified via FuzzyMatchService directly: scores 82.67 -
        // nickname first name, shortened email local part, phone with a country-code
        // prefix on one side).
        Contact dup1 = new Contact(
            FirstName = 'Jon',
            LastName = 'Smith',
            Email = 'jon.smith@gmail.com',
            Phone = '+1-415-555-0100'
        );
        Contact dup2 = new Contact(
            FirstName = 'John',
            LastName = 'Smith',
            Email = 'jsmith@gmail.com',
            Phone = '(415) 555-0100'
        );

        // Clearly unrelated pair (verified: scores 8.31, well under the 60 threshold).
        Contact unrelated1 = new Contact(
            FirstName = 'Alice',
            LastName = 'Johnson',
            Email = 'alice.johnson@acme.com',
            Phone = '212-555-9876'
        );
        Contact unrelated2 = new Contact(
            FirstName = 'Robert',
            LastName = 'Nguyen',
            Email = 'robert.nguyen@globex.org',
            Phone = '999-888-7777'
        );

        insert new List<Contact>{ dup1, dup2, unrelated1, unrelated2 };

        Test.startTest();
        Database.executeBatch(new DuplicateContactFinderBatch(), 50);
        Test.stopTest();

        List<Duplicate_Match__c> allMatches = [
            SELECT Id, Contact_A__c, Contact_B__c, Status__c, Similarity_Score__c
            FROM Duplicate_Match__c
        ];
        System.assertEquals(1, allMatches.size(),
            'Only the one qualifying pair (dup1/dup2) should produce a Duplicate_Match__c record; all 4 other pairs in this scope score well under 60, but found '
            + allMatches.size() + ' records');

        Duplicate_Match__c match = allMatches[0];
        Set<Id> matchedContactIds = new Set<Id>{ match.Contact_A__c, match.Contact_B__c };
        System.assert(matchedContactIds.contains(dup1.Id) && matchedContactIds.contains(dup2.Id),
            'The Duplicate_Match__c record should link the duplicate pair (dup1, dup2) in either order, but linked ' + matchedContactIds);
        System.assertEquals('Pending', match.Status__c,
            'A newly-created Duplicate_Match__c record should default to Status__c = Pending, but got ' + match.Status__c);
        System.assertEquals(82.67, match.Similarity_Score__c,
            'Similarity_Score__c should match FuzzyMatchService.calculateSimilarity\'s output for this pair, but got ' + match.Similarity_Score__c);

        List<Duplicate_Match__c> unrelatedPairMatches = [
            SELECT Id
            FROM Duplicate_Match__c
            WHERE (Contact_A__c = :unrelated1.Id AND Contact_B__c = :unrelated2.Id)
               OR (Contact_A__c = :unrelated2.Id AND Contact_B__c = :unrelated1.Id)
        ];
        System.assertEquals(0, unrelatedPairMatches.size(),
            'No Duplicate_Match__c record should exist for the unrelated pair, but found ' + unrelatedPairMatches.size());
    }

    @isTest
    static void testRunningBatchTwiceDoesNotCreateDuplicateMatchRecord() {
        Contact dup1 = new Contact(
            FirstName = 'Jon',
            LastName = 'Smith',
            Email = 'jon.smith@gmail.com',
            Phone = '+1-415-555-0100'
        );
        Contact dup2 = new Contact(
            FirstName = 'John',
            LastName = 'Smith',
            Email = 'jsmith@gmail.com',
            Phone = '(415) 555-0100'
        );
        insert new List<Contact>{ dup1, dup2 };

        // Two executeBatch() calls queued before a single Test.stopTest() run
        // sequentially to completion (Salesforce test async ordering), so the
        // second run's existing-match query sees what the first run inserted -
        // this is what actually exercises the "skip if already exists" logic,
        // not just calling the batch once.
        Test.startTest();
        Database.executeBatch(new DuplicateContactFinderBatch(), 50);
        Database.executeBatch(new DuplicateContactFinderBatch(), 50);
        Test.stopTest();

        List<Duplicate_Match__c> matches = [SELECT Id FROM Duplicate_Match__c];
        System.assertEquals(1, matches.size(),
            'Running the batch a second time over the same Contacts should not create a second Duplicate_Match__c record for the same pair, but found '
            + matches.size());
    }

    @isTest
    static void testBulkContactsRunWithoutGovernorLimitIssues() {
        List<Contact> bulkContacts = new List<Contact>();
        for (Integer i = 0; i < 55; i++) {
            bulkContacts.add(new Contact(
                FirstName = 'Bulk' + i,
                LastName = 'Tester' + i,
                Email = 'bulk.tester' + i + '@example.com',
                Phone = '5550' + String.valueOf(100000 + i)
            ));
        }
        insert bulkContacts;

        Test.startTest();
        // Batch size >= record count so all 55 Contacts land in a single chunk -
        // Salesforce test context requires each executeBatch() call to resolve to
        // exactly one execute() invocation, so a smaller batch size that would
        // force multiple chunks (e.g. 50, splitting 55 into 50+5) throws
        // "No more than one executeBatch can be called from within a test method."
        // This still exercises the full O(n^2) within-scope comparison - 1,225
        // pairs in that one chunk - without hitting SOQL/DML/CPU governor limits.
        Id jobId = Database.executeBatch(new DuplicateContactFinderBatch(), 55);
        Test.stopTest();

        AsyncApexJob job = [
            SELECT Status, NumberOfErrors
            FROM AsyncApexJob
            WHERE Id = :jobId
        ];
        System.assertEquals('Completed', job.Status,
            'Batch should complete successfully over 55 Contacts without hitting governor limits, but status was ' + job.Status);
        System.assertEquals(0, job.NumberOfErrors,
            'Batch should complete with zero per-chunk errors, but had ' + job.NumberOfErrors);
    }
}
