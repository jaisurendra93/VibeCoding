@isTest
private class DuplicateContactFinderSchedulerTest {

    @isTest
    static void testSchedulerRegistersACronJob() {
        // Uses a distinct name from the real production job ('Daily Duplicate
        // Contact Finder') so this test doesn't collide with the actual scheduled
        // job if one already exists in the org - Salesforce rejects scheduling two
        // active jobs with the same name.
        String jobName = 'Test Daily Duplicate Contact Finder';
        String cronExpression = '0 0 0 * * ?';

        Test.startTest();
        System.schedule(jobName, cronExpression, new DuplicateContactFinderScheduler());
        Test.stopTest();

        CronTrigger scheduledJob = [
            SELECT Id, CronJobDetail.Name
            FROM CronTrigger
            WHERE CronJobDetail.Name = :jobName
        ];

        System.assertEquals(jobName, scheduledJob.CronJobDetail.Name,
            'A CronTrigger record should exist for the scheduled job with the expected name, but got '
            + scheduledJob.CronJobDetail.Name);
    }
}
