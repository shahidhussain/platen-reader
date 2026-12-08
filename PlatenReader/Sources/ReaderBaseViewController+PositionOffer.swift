import AppKit
import Combine

// The question asked when this book was read further on another device
// (iCloud; Shared/PositionSync.swift): "Continue from iPhone at 62%?", with
// Continue and Stay, as a sheet on the book's window. The page does not move
// until the reader chooses.
extension ReaderBaseViewController {
    /// Asks whenever the book or PDF has another device's place to offer
    /// (at opening, or when one arrives while reading).
    func watchPositionOffers() {
        state.$positionOffer
            .compactMap { $0 }
            .removeDuplicates()
            // A moment's grace, so the question comes once the page is on
            // screen rather than over the book's opening.
            .debounce(for: .seconds(0.6), scheduler: RunLoop.main)
            .sink { [weak self] offer in self?.askAboutPosition(offer) }
            .store(in: &cancellables)
    }

    private func askAboutPosition(_ offer: CloudPosition) {
        // No window yet, or another sheet up (a note, a Save panel): ask
        // once it has gone.
        guard let window = view.window, window.attachedSheet == nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.state.positionOffer == offer else { return }
                self.askAboutPosition(offer)
            }
            return
        }
        let alert = NSAlert()
        alert.messageText = PositionOfferText.title(offer)
        alert.informativeText = PositionOfferText.message(offer)
        alert.addButton(withTitle: PositionOfferText.continueButton) // Return
        alert.addButton(withTitle: PositionOfferText.stayButton).keyEquivalent = "\u{1b}" // Escape
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.state.positionOffer = nil
            // A jump like any other: Back returns to where the reader was.
            if response == .alertFirstButtonReturn { self.commands.jump(to: offer.position, keepOrigin: true) }
            self.view.window?.makeFirstResponder(self.pageView)
        }
    }
}
