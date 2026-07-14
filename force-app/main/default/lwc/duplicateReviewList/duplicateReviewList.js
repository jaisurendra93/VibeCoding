import { LightningElement, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getPendingMatches from '@salesforce/apex/DuplicateReviewController.getPendingMatches';
import mergeContacts from '@salesforce/apex/ContactMergeService.mergeContacts';
import dismissMatch from '@salesforce/apex/ContactMergeService.dismissMatch';

export default class DuplicateReviewList extends LightningElement {
    matches = [];
    isLoading = true;
    loadErrorMessage;

    @wire(getPendingMatches)
    wiredMatches({ data, error }) {
        this.isLoading = false;

        if (data) {
            this.matches = data.map((match) => ({
                ...match,
                scoreLabel: Math.round(match.similarityScore) + '%'
            }));
            this.loadErrorMessage = undefined;
        } else if (error) {
            this.matches = [];
            this.loadErrorMessage = this.extractErrorMessage(error);
        }
    }

    get hasMatches() {
        return this.matches.length > 0;
    }

    get showEmptyState() {
        return !this.isLoading && !this.loadErrorMessage && this.matches.length === 0;
    }

    async handleKeepA(event) {
        await this.performMerge(event.target.dataset.matchId, 'A');
    }

    async handleKeepB(event) {
        await this.performMerge(event.target.dataset.matchId, 'B');
    }

    async performMerge(matchId, keepSide) {
        const match = this.matches.find((candidate) => candidate.matchId === matchId);
        if (!match) {
            return;
        }

        const masterContactId = keepSide === 'A' ? match.contactAId : match.contactBId;
        const duplicateContactId = keepSide === 'A' ? match.contactBId : match.contactAId;
        const keptName = keepSide === 'A' ? match.contactAName : match.contactBName;

        try {
            const result = await mergeContacts({
                masterContactId,
                duplicateContactId,
                matchRecordId: matchId
            });

            if (result.isSuccess) {
                this.removeMatchFromList(matchId);
                this.showToast('Contacts merged', `Kept ${keptName}.`, 'success');
            } else {
                this.showToast('Merge failed', result.errorMessage, 'error');
            }
        } catch (error) {
            this.showToast('Merge failed', this.extractErrorMessage(error), 'error');
        }
    }

    async handleDismiss(event) {
        const matchId = event.target.dataset.matchId;

        try {
            const wasDismissed = await dismissMatch({ matchRecordId: matchId });

            if (wasDismissed) {
                this.removeMatchFromList(matchId);
                this.showToast('Marked as not a duplicate', 'This match will no longer appear in the review list.', 'success');
            } else {
                this.showToast('Could not update this match', 'The match record could not be updated. Please try again.', 'error');
            }
        } catch (error) {
            this.showToast('Could not update this match', this.extractErrorMessage(error), 'error');
        }
    }

    removeMatchFromList(matchId) {
        this.matches = this.matches.filter((match) => match.matchId !== matchId);
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    extractErrorMessage(error) {
        if (error && error.body) {
            if (Array.isArray(error.body.pageErrors) && error.body.pageErrors.length > 0) {
                return error.body.pageErrors[0].message;
            }
            if (error.body.message) {
                return error.body.message;
            }
        }
        return (error && error.message) || 'An unknown error occurred.';
    }
}
