import Combine
import UIKit

// The question asked when this book was read further on another device
// (iCloud; Shared/PositionSync.swift): "Continue from Mac at 62%?", with
// Continue and Stay. An alert, as iOS asks any two-way question that needs
// an answer; the page does not move until the reader chooses.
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
        // Something else is showing (Settings, the contents panel): ask once
        // it has gone.
        guard presentedViewController == nil, view.window != nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.state.positionOffer == offer else { return }
                self.askAboutPosition(offer)
            }
            return
        }
        let alert = UIAlertController(title: PositionOfferText.title(offer),
                                      message: PositionOfferText.message(offer), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: PositionOfferText.stayButton, style: .cancel) { [weak self] _ in
            self?.state.positionOffer = nil
        })
        let go = UIAlertAction(title: PositionOfferText.continueButton, style: .default) { [weak self] _ in
            guard let self else { return }
            self.state.positionOffer = nil
            // A jump like any other: Back returns to where the reader was.
            self.commands.jump(to: offer.position, keepOrigin: true)
        }
        alert.addAction(go)
        alert.preferredAction = go
        present(alert, animated: true)
    }
}
