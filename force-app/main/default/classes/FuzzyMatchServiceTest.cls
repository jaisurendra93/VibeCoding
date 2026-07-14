@isTest
private class FuzzyMatchServiceTest {

    @isTest
    static void testIdenticalContactsReturnPerfectScore() {
        Contact contactA = new Contact(
            FirstName = 'Maria',
            LastName = 'Garcia',
            Email = 'maria.garcia@example.com',
            Phone = '415-555-0100'
        );
        Contact contactB = new Contact(
            FirstName = 'Maria',
            LastName = 'Garcia',
            Email = 'maria.garcia@example.com',
            Phone = '415-555-0100'
        );

        Test.startTest();
        Decimal score = FuzzyMatchService.calculateSimilarity(contactA, contactB);
        Test.stopTest();

        System.debug('Identical contacts similarity score: ' + score);
        System.assertEquals(100.00, score,
            'Two contacts with identical name, email and phone should score exactly 100, but got ' + score);
    }

    @isTest
    static void testCompletelyDifferentContactsReturnLowScore() {
        Contact contactA = new Contact(
            FirstName = 'Alice',
            LastName = 'Johnson',
            Email = 'alice.johnson@acme.com',
            Phone = '415-555-0100'
        );
        Contact contactB = new Contact(
            FirstName = 'Robert',
            LastName = 'Nguyen',
            Email = 'robert.nguyen@globex.org',
            Phone = '999-888-7777'
        );

        Test.startTest();
        Decimal score = FuzzyMatchService.calculateSimilarity(contactA, contactB);
        Test.stopTest();

        System.debug('Completely different contacts similarity score: ' + score);
        System.assert(score < 25,
            'Two contacts with completely different name, email and phone should score low (below 25), but got ' + score);
    }

    @isTest
    static void testNearDuplicateContactsReturnHighScore() {
        // Same person, but with typical real-world formatting differences: a
        // nickname vs. full first name, a shortened email local part, and a
        // phone number written with different punctuation/country-code prefix.
        Contact contactA = new Contact(
            FirstName = 'Jon',
            LastName = 'Smith',
            Email = 'jon.smith@gmail.com',
            Phone = '+1-415-555-0100'
        );
        Contact contactB = new Contact(
            FirstName = 'John',
            LastName = 'Smith',
            Email = 'jsmith@gmail.com',
            Phone = '(415) 555-0100'
        );

        Test.startTest();
        Decimal score = FuzzyMatchService.calculateSimilarity(contactA, contactB);
        Test.stopTest();

        // Printed so the actual value can be manually reviewed for sanity, per
        // the requirement that a human eyeball the real number.
        System.debug('Near-duplicate contacts similarity score: ' + score);

        // Threshold kept at 60, not 75/85, based on observed scores across several
        // manually-run pairs. This pair now scores 82.67 once phone comparison
        // normalizes the leading country-code prefix (it was only 62.67 before
        // that fix, since "+1-415-555-0100" and "(415) 555-0100" didn't normalize
        // to the same digit string). The weakest real duplicate signal we've found
        // is the nickname case below at 76.00, and the strongest real non-duplicate
        // is "Michael Johnson" vs "Michael Roberts" at 29.60 (see
        // testDifferentPeopleSharingFirstNameScoreLow) - a 46-point gap between
        // them. 60 sits comfortably inside that gap; there's no evidence from these
        // examples that a stricter threshold buys anything but false negatives.
        System.assert(score > 60,
            'Likely-duplicate contacts with minor name/email/phone formatting differences should score above 60, but got ' + score);
    }

    @isTest
    static void testFirstLastNameSwapDoesNotLowerScore() {
        // Simulates a common data-entry error: First/Last entered in the wrong
        // fields on one record. Email and phone are kept identical so this test
        // isolates the name-order-swap fix - without it, "John Smith" vs "Smith
        // John" would score like two unrelated names on the name component alone.
        Contact contactA = new Contact(
            FirstName = 'John',
            LastName = 'Smith',
            Email = 'john.smith@example.com',
            Phone = '415-555-0100'
        );
        Contact contactB = new Contact(
            FirstName = 'Smith',
            LastName = 'John',
            Email = 'john.smith@example.com',
            Phone = '415-555-0100'
        );

        Test.startTest();
        Decimal score = FuzzyMatchService.calculateSimilarity(contactA, contactB);
        Test.stopTest();

        System.debug('First/Last swapped similarity score: ' + score);
        System.assertEquals(100.00, score,
            'A First/Last name swap on an otherwise-identical contact should still score 100, but got ' + score);
    }

    @isTest
    static void testPhoneCountryCodePrefixStillMatches() {
        // Same number, but one side carries a leading country-code prefix the
        // other doesn't. Everything else matches exactly, isolating the phone fix.
        Contact contactA = new Contact(
            FirstName = 'Dana',
            LastName = 'Ortiz',
            Email = 'dana.ortiz@example.com',
            Phone = '+502-555-1234'
        );
        Contact contactB = new Contact(
            FirstName = 'Dana',
            LastName = 'Ortiz',
            Email = 'dana.ortiz@example.com',
            Phone = '555-1234'
        );

        Test.startTest();
        Decimal score = FuzzyMatchService.calculateSimilarity(contactA, contactB);
        Test.stopTest();

        System.debug('Phone with country-code prefix similarity score: ' + score);
        System.assertEquals(100.00, score,
            'The same phone number differing only by a leading country-code prefix should still score 100, but got ' + score);
    }

    @isTest
    static void testPhoneCollisionWithoutCountryCodeMarkerIsNotAMatch() {
        // Adversarial case found by stress-testing the country-code fix: identical
        // name and email (worth 80 of the 100 points on their own), but the phones
        // are NOT the same number - "555-1234" is simply missing an area code, not
        // a country-code-stripped version of "800-555-1234". Neither side has a
        // "+" or "00" prefix, so there's no evidence of an actual country code -
        // before this fix, the digit-count-only heuristic wrongly matched these
        // and produced a false 100. It should now correctly score 80 (name +
        // email only; phone contributes 0).
        Contact contactA = new Contact(
            FirstName = 'Test',
            LastName = 'Person',
            Email = 'test.person@example.com',
            Phone = '800-555-1234'
        );
        Contact contactB = new Contact(
            FirstName = 'Test',
            LastName = 'Person',
            Email = 'test.person@example.com',
            Phone = '555-1234'
        );

        Test.startTest();
        Decimal score = FuzzyMatchService.calculateSimilarity(contactA, contactB);
        Test.stopTest();

        System.debug('Phone collision without country-code marker similarity score: ' + score);
        System.assert(Math.abs(score - 80) <= 1,
            'A locally-truncated phone number with no +/00 marker should not be treated as a country-code match - expected ~80 (name+email only), but got ' + score);
    }

    @isTest
    static void testNicknameSamePersonScoresHigherConfidence() {
        // A stronger duplicate signal than the "Jon"/"John" case: nickname first
        // name, but email domain and phone (once normalized) both match exactly.
        Contact contactA = new Contact(
            FirstName = 'Mike',
            LastName = 'Johnson',
            Email = 'mike.johnson@techcorp.com',
            Phone = '212-555-3344'
        );
        Contact contactB = new Contact(
            FirstName = 'Michael',
            LastName = 'Johnson',
            Email = 'mjohnson@techcorp.com',
            Phone = '(212) 555-3344'
        );

        Test.startTest();
        Decimal score = FuzzyMatchService.calculateSimilarity(contactA, contactB);
        Test.stopTest();

        System.debug('Nickname same-person similarity score: ' + score);
        System.assert(score > 70,
            'Same person with a nickname but matching email domain and phone should score above 70, but got ' + score);
    }

    @isTest
    static void testDifferentPeopleSharingFirstNameScoreLow() {
        // Deliberately adversarial: two genuinely different people who happen to
        // share a first name. Everything else (last name, email, phone) differs.
        // This is the false-positive risk case the 60 threshold above is checked
        // against - a same-first-name coincidence alone must not read as a duplicate.
        Contact contactA = new Contact(
            FirstName = 'Michael',
            LastName = 'Johnson',
            Email = 'michael.johnson@techcorp.com',
            Phone = '212-555-3344'
        );
        Contact contactB = new Contact(
            FirstName = 'Michael',
            LastName = 'Roberts',
            Email = 'mroberts@retailplus.com',
            Phone = '773-555-9821'
        );

        Test.startTest();
        Decimal score = FuzzyMatchService.calculateSimilarity(contactA, contactB);
        Test.stopTest();

        System.debug('Different people sharing a first name similarity score: ' + score);
        System.assert(score < 50,
            'Two different people who only share a first name should not score as a likely duplicate (below 50), but got ' + score);
    }

    @isTest
    static void testNullEmailAndPhoneDoNotThrow() {
        Contact contactA = new Contact(
            FirstName = 'Pat',
            LastName = 'Lee',
            Email = null,
            Phone = null
        );
        Contact contactB = new Contact(
            FirstName = 'Pat',
            LastName = 'Lee',
            Email = 'pat.lee@example.com',
            Phone = '415-555-0100'
        );

        Decimal score;
        Boolean exceptionThrown = false;

        Test.startTest();
        try {
            score = FuzzyMatchService.calculateSimilarity(contactA, contactB);
        } catch (Exception e) {
            exceptionThrown = true;
        }
        Test.stopTest();

        System.assert(!exceptionThrown,
            'calculateSimilarity should not throw when Email and Phone are null on one side');
        System.assert(score != null,
            'calculateSimilarity should return a non-null score even when Email/Phone are null');
        System.assert(score >= 0 && score <= 100,
            'Score should always fall within the 0-100 range, but got ' + score);

        // Names match exactly (100 * 40% weight); null Email/Phone contribute 0
        // for their 40% and 20% weights respectively, so the expected total is
        // exactly the name-only contribution.
        System.assertEquals(40.00, score,
            'With identical names but null Email/Phone on one side, score should equal the name-only weighted contribution of 40, but got ' + score);
    }
}
