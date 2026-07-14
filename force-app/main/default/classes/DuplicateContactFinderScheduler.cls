/**
 * Schedulable wrapper around DuplicateContactFinderBatch, so the existing batch
 * class can run on a recurring schedule without any changes to it.
 *
 * This class does not schedule itself just by existing - System.schedule() must be
 * run once to actually register the job. Two ways to do that:
 *   1. Setup UI: Setup -> Apex Classes -> Schedule Apex, pick this class, and enter
 *      a time (the UI builds the cron expression for you).
 *   2. Execute Anonymous, calling System.schedule() directly with a cron expression.
 *
 * Cron expression for "every day at 00:00:00 (midnight)": 0 0 0 * * ?
 * Format is: seconds minutes hours day-of-month month day-of-week (optional year).
 */
public class DuplicateContactFinderScheduler implements Schedulable {

    public void execute(SchedulableContext sc) {
        Database.executeBatch(new DuplicateContactFinderBatch(), 50);
    }
}
