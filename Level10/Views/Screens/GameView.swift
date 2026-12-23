//
//  GameView.swift
//  Level10
//
//  Created by Dennis Beatty on 5/15/22.
//

import SwiftUI

private let gameCoordinateSpaceName = "gameCoordinateSpace"

private enum FlyingCardFace {
    case front(Card)
    case back
}

private struct CardFlight {
    let face: FlyingCardFace
    let source: CGPoint
    let target: CGPoint
    let sourceScale: CGFloat
    let targetScale: CGFloat
    var revealsFace = false
}

private struct FlyingCardView: View, Animatable {
    let flight: CardFlight
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private var reveal: CGFloat {
        flight.revealsFace ? min(1, max(0, (progress - 0.15) / 0.45)) : 1
    }

    var body: some View {
        Group {
            if case .front(let card) = flight.face, reveal >= 0.5 {
                CardView(card: card)
            } else {
                CardBackView()
            }
        }
        .rotation3DEffect(.degrees(180 * (reveal < 0.5 ? reveal : reveal - 1)), axis: (x: 0, y: 1, z: 0))
        .scaleEffect(flight.sourceScale + (flight.targetScale - flight.sourceScale) * progress)
        .position(x: flight.source.x + (flight.target.x - flight.source.x) * progress,
                  y: flight.source.y + (flight.target.y - flight.source.y) * progress)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct LocalCardMove: Identifiable {
    struct Discard {
        let card: Card
        let playerToSkip: String?
        let source: CGRect?
        let hand: [Card]
        let newCard: Card?
        let index: Int?
    }

    enum Action {
        case draw(DrawSource)
        case discard(Discard)
    }

    let id = UUID()
    let action: Action
    let previousDiscard: Card?
    let previousCount: Int?
}

private enum CardLocation: Hashable {
    case stock, discard, newCard, handArea
    case handCard(Int)
    case opponent(String)
    case tableGroup(String, Int)
}

private struct CardFramesKey: PreferenceKey {
    static let defaultValue: [CardLocation: CGRect] = [:]

    static func reduce(value: inout [CardLocation: CGRect], nextValue: () -> [CardLocation: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    func recordCardFrame(_ location: CardLocation) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: CardFramesKey.self,
                                       value: [location: geometry.frame(in: .named(gameCoordinateSpaceName))])
            }
        }
    }
}

struct GameView: View {
    @EnvironmentObject var viewModel: GameViewModel
    @State var displayScores = false
    @State private var cardFrames: [CardLocation: CGRect] = [:]
    @State private var flights: [CardFlight] = []
    @State private var landingTableMove: UUID?
    @State private var selectedTableSources: [(card: Card, center: CGPoint)] = []
    @State private var flightProgress: CGFloat = 0
    @State private var localMove: LocalCardMove?
    @State private var remoteMoves: [RemoteCardMove] = []
    @State private var stockDrawQueued = false
    @State private var localPhase = LocalFlightPhase.waiting

    private enum LocalFlightPhase {
        case waiting, flying, landed
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let handGridWidth: CGFloat = 296
    private let handSpacing: CGFloat = 8

    private var boardBusy: Bool { localMove != nil || !remoteMoves.isEmpty }

    private var canDrawFromStock: Bool {
        viewModel.currentPlayer != nil && viewModel.isCurrentPlayer
            && !viewModel.hasDrawn && viewModel.roundWinner == nil
    }

    private var canQueueStockDraw: Bool {
        localMove == nil && !remoteMoves.isEmpty && !stockDrawQueued && canDrawFromStock
    }

    private var localDiscard: LocalCardMove.Discard? {
        guard case .discard(let discard) = localMove?.action else { return nil }
        return discard
    }

    private var displayedHand: [Card] { localDiscard?.hand ?? viewModel.hand }

    private var displayedNewCard: Card? {
        if let localDiscard { return localDiscard.newCard }
        return viewModel.newCard
    }

    private var displayedRoundWinner: Player? { boardBusy ? nil : viewModel.roundWinner }

    private var smallSize = DeviceTypes.ScreenSize.maxLength < 800
    
    private var gridItemLayout = [
        GridItem(.flexible()),
        GridItem(.flexible()),
        GridItem(.flexible()),
        GridItem(.flexible()),
        GridItem(.flexible())
    ]
    
    var body: some View {
        ZStack {
            Color.violet700.ignoresSafeArea()
            
            // MARK: Player tables
            
            VStack {
                VStack(alignment: .leading, spacing: smallSize ? 4 : 16) {
                    ForEach(viewModel.players) { player in
                        if viewModel.remainingPlayers.contains(player.id) {
                            HStack(spacing: smallSize ? 4 : 6) {
                                StatusIndicator(status: viewModel.isConnected(playerId: player.id) ? .online : .offline)
                                    .frame(width: 10, height: 10, alignment: .center)
                                
                                Text(player.id == UserManager.shared.id ? "You" : player.name)
                                    .font(.system(size: 18.0, weight: player.id == viewModel.currentPlayer ? .bold : .semibold, design: .rounded))
                                    .foregroundColor(.white)
                                    .strikethrough(viewModel.skippedPlayers.contains(player.id))
                                    .underline(player.id == viewModel.currentPlayer)
                                    .lineLimit(1)
                                    .frame(maxWidth: 100, alignment: .leading)
                                    .opacity(player.id == viewModel.currentPlayer ? 1.0 : 0.6)
                            
                                Spacer()
                                
                                Text(displayedHandCount(for: player.id).map(String.init) ?? "")
                                    .font(.system(size: 12.0, weight: .semibold, design: .rounded))
                                    .foregroundColor(.violet300)
                                    .frame(width: 16)
                                    .recordCardFrame(.opponent(player.id))
                                self.playerTable(player.id)
                            }
                        }
                    }
                }
                .padding(.horizontal)
                .allowsHitTesting(!boardBusy)
                
                Spacer()
                
                // MARK: Draw and discard piles
                
                HStack {
                    Spacer()
                    
                    Button {
                        onTapDrawPile()
                    } label: {
                        CardBackView()
                    }
                    .recordCardFrame(.stock)
                    .allowsHitTesting(!boardBusy || canQueueStockDraw)
                    
                    Spacer()
                    
                    Button {
                        onTapDiscardPile()
                    } label: {
                        if let discardTop = displayedDiscardPileTopCard {
                            CardView(card: discardTop)
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 13)
                                    .strokeBorder(Color.violet400)
                                
                                Text("Discard Pile")
                                    .font(.system(size: 16, weight: .bold, design: .rounded))
                                    .multilineTextAlignment(.center)
                                    .foregroundColor(.violet400)
                            }
                            .frame(width: 80, height: 112)
                        }
                    }
                    .recordCardFrame(.discard)
                    .allowsHitTesting(!boardBusy)
                    
                    Spacer()
                }
                
                Spacer()
                
                // MARK: Player table
                
                if !viewModel.completedLevel {
                    self.ownTable()
                        .frame(maxHeight: 100)
                        .padding(smallSize ? .horizontal : .all)
                        .allowsHitTesting(!boardBusy)
                }
                
                // MARK: Player hand
                
                HStack(spacing: handSpacing) {
                    if let newCard = displayedNewCard {
                        Button {
                            if viewModel.isCurrentPlayer && viewModel.hasDrawn {
                                HapticManager.playSelectionChanged()
                                viewModel.newCardSelected = !viewModel.newCardSelected
                            }
                        } label: {
                            CardView(card: newCard)
                                .overlay { selectionHighlight(localDiscard.map { $0.index == nil } ?? viewModel.newCardSelected) }
                                .scaleEffect(0.65)
                                .frame(width: 54, height: 74)
                                .opacity(newCardIsInFlight ? 0 : 1)
                                .recordCardFrame(.newCard)
                        }
                        .transition(.identity)
                    }
                    
                    LazyVGrid(columns: gridItemLayout, spacing: 8.0) {
                        ForEach(handSlots) { slot in
                            let i = slot.index
                            Button {
                                if viewModel.isCurrentPlayer && viewModel.hasDrawn {
                                    HapticManager.playSelectionChanged()
                                    viewModel.toggleIndexSelected(i)
                                }
                            } label: {
                                CardView(card: slot.card)
                                    .overlay { selectionHighlight(localDiscard.map { $0.index == i } ?? viewModel.selectedIndices.contains(i)) }
                                    .scaleEffect(0.65)
                                    .frame(width: 54, height: 74)
                                    .opacity(localPhase != .waiting && localDiscard?.index == i ? 0 : 1)
                                    .recordCardFrame(.handCard(i))
                            }
                            .transition(.identity)
                        }
                    }
                    .frame(width: handGridWidth)
                }
                .recordCardFrame(.handArea)
                .padding(.horizontal)
                .padding(.bottom)
                .allowsHitTesting(!boardBusy)
            }

            ForEach(Array(flights.enumerated()), id: \.offset) { _, flight in
                FlyingCardView(flight: flight, progress: flightProgress)
            }

            // MARK: Error/warning banner
            
            ZStack(alignment: .top) {
                if let joinError = viewModel.error {
                    ErrorBanner(message: joinError, displaySeconds: 5, type: .warning) {
                        withAnimation { viewModel.error = nil }
                    }
                    .zIndex(1)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .animation(.easeInOut, value: viewModel.error)
                }
            }
            
            // MARK: Modals
            
            ZStack(alignment: .bottom) {
                if let winner = displayedRoundWinner {
                    Color(uiColor: .systemBackground)
                        .opacity(0.25)
                        .transition(.opacity)
                        .animation(.easeInOut, value: viewModel.showLeaveModal)
                        .background(.ultraThinMaterial)
                    
                    RoundCompleteModal(currentScreen: $viewModel.currentScreen,
                                       completedLevel: viewModel.completedLevel,
                                       gameOver: viewModel.gameOver,
                                       winner: winner)
                    .zIndex(1)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.easeInOut, value: viewModel.showLeaveModal)
                } else if viewModel.selectPlayerToSkip {
                    Color(uiColor: .systemBackground)
                        .opacity(0.25)
                        .transition(.opacity)
                        .animation(.easeInOut, value: viewModel.showLeaveModal)
                        .background(.ultraThinMaterial)
                    
                    SkipSelectModal(displayModal: $viewModel.selectPlayerToSkip,
                                    players: viewModel.players,
                                    skippedPlayers: viewModel.skippedPlayers) { playerId in
                        discardCard(playerToSkip: playerId)
                    }
                    .zIndex(1)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.easeInOut, value: viewModel.showLeaveModal)
                } else if viewModel.showLeaveModal {
                    Color(uiColor: .systemBackground)
                        .opacity(0.25)
                        .transition(.opacity)
                        .animation(.easeInOut, value: viewModel.showLeaveModal)
                        .background(.ultraThinMaterial)
                        .onTapGesture {
                            withAnimation { viewModel.showLeaveModal = false }
                        }
                    
                    LeaveConfirmModal(showModal: $viewModel.showLeaveModal, midRound: true)
                        .zIndex(1)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .animation(.easeInOut.delay(0.1), value: viewModel.showLeaveModal)
                }
            }
            .ignoresSafeArea()
            .animation(.easeInOut, value: displayedRoundWinner?.id)
            
            // MARK: Score Modal
            
            ZStack(alignment: .trailing) {
                if displayScores {
                    Color(uiColor: .systemBackground)
                        .opacity(0.25)
                        .transition(.opacity)
                        .animation(.easeInOut, value: displayScores)
                        .background(.ultraThinMaterial)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation { displayScores = false }
                        }
                    
                    ScoreView(inModal: true)
                        .padding(.leading, 24)
                        .zIndex(1)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .animation(.easeInOut.delay(0.1), value: displayScores)
                }
            }
        }
        .coordinateSpace(name: gameCoordinateSpaceName)
        .onPreferenceChange(CardFramesKey.self) { cardFrames = $0 }
        .onReceive(viewModel.cardAnimationEvents) { event in
            switch event {
            case .reset: resetCardAnimations()
            case .move(let move): remoteMoves.append(move)
            }
        }
        .task(id: localMove?.id ?? remoteMoves.first?.id) {
            guard !Task.isCancelled else { return }
            if let localMove {
                await playLocalMove(localMove)
            } else if let move = remoteMoves.first {
                await playRemoteMove(move)
            }
        }
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local).onEnded({ value in
            if value.translation.width > 50 {
                withAnimation {
                    if displayScores {
                        displayScores = false
                    } else {
                        viewModel.showLeaveModal = true
                    }
                }
            } else if value.translation.width < -50 {
                withAnimation { displayScores = true }
            }
        }))
    }
    
    private struct HandSlot: Identifiable {
        let id: String
        let index: Int
        let card: Card
    }

    private var handSlots: [HandSlot] {
        var occurrences: [String: Int] = [:]
        return displayedHand.enumerated().map { index, card in
            let face = "\(card.color.rawValue)-\(card.value.rawValue)"
            let occurrence = occurrences[face, default: 0]
            occurrences[face] = occurrence + 1
            return HandSlot(id: "\(face)-\(occurrence)", index: index, card: card)
        }
    }

    private func selectionHighlight(_ selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 13)
            .fill(.white)
            .opacity(selected ? 0.5 : 0)
    }

    private var newCardIsInFlight: Bool {
        switch localMove?.action {
        case .draw: return true
        case .discard(let discard): return localPhase != .waiting && discard.index == nil
        case nil: return false
        }
    }

    private var displayedDiscardPileTopCard: Card? {
        if let localMove {
            switch localMove.action {
            case .discard(let discard):
                return localPhase == .landed ? discard.card : localMove.previousDiscard
            case .draw where localPhase == .waiting:
                return localMove.previousDiscard
            case .draw:
                break
            }
        }

        switch remoteMoves.first?.action {
        case .drawFromStock(let previous), .discard(_, let previous), .addToTable(_, let previous):
            return previous
        case .drawFromDiscard(let drawn, let revealed):
            return localMove == nil && !flights.isEmpty ? revealed : drawn
        case nil:
            return viewModel.pendingRemoteDraw ?? viewModel.discardPileTopCard
        }
    }

    private func displayedHandCount(for playerId: String) -> Int? {
        if playerId == UserManager.shared.id, let localMove, localPhase != .landed { return localMove.previousCount }
        if let hand = remoteMoves.first(where: { $0.hand.playerId == playerId })?.hand {
            return hand.previousCount
        }
        if let hand = viewModel.pendingRemoteDiscard, hand.playerId == playerId {
            return hand.previousCount
        }
        return viewModel.handCounts[playerId]
    }

    private func tableGroupPresentation(_ playerId: String, index: Int, cards: [Card]) -> (cards: [Card], hidden: Set<Int>) {
        for move in remoteMoves {
            guard case .addToTable(let addition, _) = move.action,
                  addition.playerId == playerId, addition.groupIndex == index else { continue }
            if landingTableMove == move.id {
                return (addition.after, Set(addition.addedIndices))
            }
            return (addition.before, [])
        }
        return (cards, [])
    }

    private func tableSlotWidth(groupWidth: CGFloat, cardCount: Int) -> CGFloat {
        (groupWidth - 10) / CGFloat(cardCount)
    }

    private func playerTable(_ playerId: String) -> some View {
        HStack(spacing: 6) {
            let levelGroups = viewModel.levelGroups(player: playerId)
            
            if let playerTable = viewModel.table[playerId] {
                ForEach(levelGroups.indices, id: \.self) { index in
                    let presentation = tableGroupPresentation(playerId, index: index, cards: playerTable[index])
                    let group = presentation.cards

                    Button {
                        onTapPlayerTable(playerId: playerId, groupIndex: index)
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .foregroundColor(.violet900)
                                .overlay {
                                    GeometryReader { geometry in
                                        HStack(spacing: -1) {
                                            ForEach(group.indices, id: \.self) { cardIndex in
                                                CardView(card: group[cardIndex])
                                                    .scaleEffect(0.25)
                                                    .frame(width: tableSlotWidth(groupWidth: geometry.size.width, cardCount: group.count))
                                                    .opacity(presentation.hidden.contains(cardIndex) ? 0 : 1)
                                            }
                                        }
                                        .frame(width: geometry.size.width - 20, height: 40)
                                        .padding(.horizontal, 10)
                                    }
                                }
                        }
                        .frame(height: 40)
                    }
                    .recordCardFrame(.tableGroup(playerId, index))
                }
            } else {
                ForEach(levelGroups.indices, id: \.self) { i in
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .foregroundColor(.violet900)
                        
                        Text(levelGroups[i].toString())
                            .font(.system(size: 16.0, weight: .semibold, design: .rounded))
                            .foregroundColor(.violet300)
                    }
                    .frame(height: 40)
                }
            }
        }
    }
    
    private func ownTable() -> some View {
        HStack(spacing: 6) {
            let levelGroups = viewModel.levelGroups(player: UserManager.shared.id ?? "b95e86d7-82d5-4444-9322-2a7405f64fb8")
            
            ForEach(levelGroups.indices, id: \.self) { index in
                Button {
                    onTapSelfTable(groupIndex: index)
                } label: {
                    if let group = viewModel.tempTable[index] {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .foregroundColor(.violet900)
                                .overlay {
                                    VStack(spacing: 2) {
                                        Text(levelGroups[index].toString())
                                            .font(.system(size: 14.0, weight: .regular , design: .rounded))
                                            .foregroundColor(.violet300)
                                            .padding(.top, 4)
                                        
                                        GeometryReader { geometry in
                                            HStack(spacing: group.count >= 12 || group.count < 5 ? -3 : -4) {
                                                ForEach(group.indices, id: \.self) { cardIndex in
                                                    CardView(card: group[cardIndex])
                                                        .scaleEffect(0.5)
                                                        .frame(width: (geometry.size.width - 10) / CGFloat(group.count))
                                                }
                                            }
                                            .frame(width: geometry.size.width - 20, height: 60)
                                            .padding(.horizontal, 10)
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        Button {
                                            viewModel.clearTempTableGroup(index)
                                        } label: {
                                            ZStack {
                                                Circle()
                                                    .frame(width: 18, height: 18)
                                                    .foregroundColor(.violet400)
                                                
                                                Image(systemName: "xmark")
                                                    .foregroundColor(.violet900)
                                                    .imageScale(.small)
                                                    .frame(width: 14, height: 14)
                                            }
                                            .padding(2)
                                            .frame(width: 44, height: 44)
                                            .offset(x: 10, y: -10)
                                        }
                                    }
                                }
                        }
                        .frame(height: 90)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .foregroundColor(.violet900)
                            
                            Text(levelGroups[index].toString())
                                .font(.system(size: 16.0, weight: .semibold, design: .rounded))
                                .foregroundColor(.violet300)
                        }
                        .frame(height:90)
                    }
                }
            }
        }
    }
    
    private func tabledGroupSpacing(cardCount: Int) -> CGFloat {
        switch cardCount {
        case 2: return -100
        case 3: return -65
        case 4: return -48
        case 5: return -40
        case 6: return -34
        case 7: return -30
        case 8: return -27
        case 9: return -24
        case 10: return -22
        case 11: return -20
        default: return CGFloat(-30 + cardCount)
        }
    }
    
    private func tabledCardFrameWidth(screenWidth: CGFloat, groupCount: Int, cardCount: Int) -> CGFloat {
        return (screenWidth - 100 / CGFloat(groupCount)) / CGFloat(cardCount)
    }
    
    private func drawCard(source: DrawSource) {
        guard !viewModel.hasDrawn else {
            withAnimation { viewModel.error = "You can't draw twice in the same turn silly 😋" }
            return
        }
        
        HapticManager.playMediumImpact()
        
        startLocalMove(.draw(source))
    }

    private func onTapDiscardPile() {
        guard viewModel.currentPlayer == UserManager.shared.id else {
            withAnimation { viewModel.error = "Watch it bud! It's not your turn yet 😠" }
            return
        }
        
        guard viewModel.hasDrawn else {
            guard viewModel.discardPileTopCard != nil else {
                withAnimation { viewModel.error = "What are you trying to draw? The discard pile is empty... 🕵️‍♂️" }
                return
            }
            
            guard viewModel.discardPileTopCard!.value != .skip else {
                withAnimation { viewModel.error = "You can't draw a skip that has already been discarded 😂" }
                return
            }
            
            drawCard(source: .discardPile)
            return
        }
        
        guard viewModel.selectedCards.count == 1 else {
            withAnimation {
                if viewModel.selectedCards.count == 0 {
                    viewModel.error = "You need to select a card in your hand before you can discard it silly 😄"
                } else {
                    viewModel.error = "Nice try, but you can only discard one card at a time 🧐"
                }
            }
            return
        }
                
        if !viewModel.settings.skipNextPlayer,
           viewModel.selectedCards.first?.value == .skip {
            HapticManager.playLightImpact()
            withAnimation { viewModel.selectPlayerToSkip = true }
        } else {
            HapticManager.playMediumImpact()
            discardCard(playerToSkip: nil)
        }
    }

    private func discardCard(playerToSkip: String?) {
        guard !boardBusy, viewModel.isCurrentPlayer, viewModel.selectedCards.count == 1,
              let card = viewModel.selectedCards.first else { return }
        if let playerToSkip {
            guard card.value == .skip, !viewModel.settings.skipNextPlayer,
                  viewModel.skippablePlayers.contains(playerToSkip) else { return }
        }
        let index = viewModel.newCardSelected ? nil : viewModel.selectedIndices.first
        let source = index.map(CardLocation.handCard) ?? .newCard
        let discard = LocalCardMove.Discard(card: card, playerToSkip: playerToSkip, source: cardFrames[source],
                                            hand: viewModel.hand, newCard: viewModel.newCard, index: index)
        startLocalMove(.discard(discard))
    }

    private func onTapDrawPile() {
        if boardBusy {
            if canQueueStockDraw { stockDrawQueued = true }
            return
        }

        guard viewModel.currentPlayer == UserManager.shared.id else {
            withAnimation { viewModel.error = "Watch it bud! It's not your turn yet 😠" }
            return
        }
        
        guard !viewModel.hasDrawn else {
            withAnimation { viewModel.error = "You can't draw twice in the same turn silly 😋" }
            return
        }
        
        drawCard(source: .drawPile)
    }
    
    private func onTapPlayerTable(playerId: String, groupIndex: Int) {
        if !viewModel.completedLevel && playerId == UserManager.shared.id {
            onTapSelfTable(groupIndex: groupIndex)
        } else {
            selectedTableSources = viewModel.selectedIndices.compactMap { index in
                guard viewModel.hand.indices.contains(index),
                      let center = cardFrames[.handCard(index)]?.center else { return nil }
                return (viewModel.hand[index], center)
            }
            if viewModel.newCardSelected, let card = viewModel.newCard,
               let center = cardFrames[.newCard]?.center {
                selectedTableSources.append((card, center))
            }
            viewModel.addToPlayerTable(playerId: playerId, index: groupIndex)
        }
    }
    
    private func onTapSelfTable(groupIndex: Int) {
        guard viewModel.currentPlayer == UserManager.shared.id else { return }
        guard viewModel.selectedIndices.count > 0 || viewModel.newCardSelected else { return }
        viewModel.addToTable(groupIndex)
    }
    
    private func startLocalMove(_ action: LocalCardMove.Action) {
        guard !boardBusy else { return }
        localMove = LocalCardMove(action: action, previousDiscard: viewModel.discardPileTopCard,
                                  previousCount: UserManager.shared.id.flatMap { viewModel.handCounts[$0] })
    }

    @MainActor
    private func playLocalMove(_ move: LocalCardMove) async {
        do {
            switch move.action {
            case .draw(let source):
                let sourceFrame = cardFrames[source == .drawPile ? .stock : .discard]
                let card = try await NetworkManager.shared.drawCard(source: source)
                guard isPlaying(move) else { return }
                viewModel.applyDraw(card)
                if let sourceFrame, let handAreaFrame = cardFrames[.handArea] {
                    // The new card is centered one half grid plus spacing to the left of the row center.
                    let target = CGPoint(x: handAreaFrame.midX - (handGridWidth + handSpacing) / 2,
                                         y: handAreaFrame.midY)
                    await play(CardFlight(face: .front(card), source: sourceFrame.center, target: target,
                                          sourceScale: 1, targetScale: 0.65, revealsFace: source == .drawPile))
                }
            case .discard(let discard):
                let hand = try await NetworkManager.shared.discardCard(card: discard.card, playerToSkip: discard.playerToSkip)
                guard isPlaying(move) else { return }
                viewModel.applyDiscard(hand: hand)
                if let source = discard.source, let target = cardFrames[.discard] {
                    await play(CardFlight(face: .front(discard.card), source: source.center, target: target.center,
                                          sourceScale: 0.65, targetScale: 1))
                }
                guard isPlaying(move) else { return }
                if localPhase == .flying {
                    // Commit the pile and remove the overlay before reflowing the hand.
                    flights = []
                    localPhase = .landed
                    try? await Task.sleep(nanoseconds: Self.displayInterval)
                }
            }
        } catch {
            guard isPlaying(move) else { return }
            switch error {
            case let error as CardDrawError:
                viewModel.showDrawError(error)
            case let error as DiscardError:
                viewModel.showDiscardError(error)
            case is ChannelRequestError:
                withAnimation { viewModel.error = "Couldn’t confirm that move. Refreshing the game…" }
                NetworkManager.shared.refreshGameState()
            default:
                withAnimation { viewModel.error = "Couldn’t connect to the game. Please try again." }
            }
        }

        guard isPlaying(move) else { return }
        flights = []
        let reflow = localPhase == .landed && !reduceMotion
        withAnimation(reflow ? .easeInOut(duration: 0.2) : nil) {
            localMove = nil
        }
        localPhase = .waiting
    }

    private func isPlaying(_ move: LocalCardMove) -> Bool {
        !Task.isCancelled && localMove?.id == move.id
    }

    @MainActor
    private func playRemoteMove(_ move: RemoteCardMove) async {
        if case .addToTable(let addition, _) = move.action {
            await playTableAddition(addition, move: move)
        } else if let hand = cardFrames[.opponent(move.hand.playerId)] {
            // Leave room for the card just below the count, clear of the name and table.
            let player = CGPoint(x: hand.midX, y: hand.maxY + 16)
            let face: FlyingCardFace
            let pile: CardLocation
            let drawing: Bool
            switch move.action {
            case .drawFromStock:
                (face, pile, drawing) = (.back, .stock, true)
            case .drawFromDiscard(let card, _):
                (face, pile, drawing) = (.front(card), .discard, true)
            case .discard(let card, _):
                (face, pile, drawing) = (.front(card), .discard, false)
            case .addToTable:
                return
            }

            if let pile = cardFrames[pile]?.center {
                await play(CardFlight(face: face, source: drawing ? pile : player, target: drawing ? player : pile,
                                      sourceScale: drawing ? 1 : 0.22, targetScale: drawing ? 0.22 : 1))
            }
        }

        guard !Task.isCancelled, remoteMoves.first?.id == move.id else { return }
        flights = []
        landingTableMove = nil
        remoteMoves.removeFirst()
        if case .addToTable = move.action, move.hand.playerId != UserManager.shared.id {
            HapticManager.playSoftImpact()
        }
        if remoteMoves.isEmpty, stockDrawQueued {
            stockDrawQueued = false
            if canDrawFromStock { drawCard(source: .drawPile) }
        }
    }

    @MainActor
    private func playTableAddition(_ addition: TableAddition, move: RemoteCardMove) async {
        let local = move.hand.playerId == UserManager.shared.id
        var sources = local ? selectedTableSources : []
        if local { selectedTableSources.removeAll() }

        guard !reduceMotion, let target = cardFrames[.tableGroup(addition.playerId, addition.groupIndex)],
              let hand = cardFrames[.opponent(move.hand.playerId)] else { return }
        let handCenter = CGPoint(x: hand.midX, y: hand.maxY + 16)
        let distance = tableSlotWidth(groupWidth: target.width, cardCount: addition.after.count) - 1
        let middle = CGFloat(addition.after.count - 1) / 2
        let cards = addition.addedIndices.map { index in
            let card = addition.after[index]
            let source = sources.firstIndex { $0.card == card }.map { sources.remove(at: $0).center }
            let destination = CGPoint(x: target.midX + (CGFloat(index) - middle) * distance, y: target.midY)
            return CardFlight(face: .front(card), source: source ?? handCenter, target: destination,
                              sourceScale: source == nil ? 0.22 : 0.65, targetScale: 0.25)
        }

        landingTableMove = move.id
        await play(cards)
    }

    private static let displayInterval: UInt64 = 20_000_000
    private static let flightDuration = 0.34

    @MainActor
    private func play(_ cardFlight: CardFlight) async {
        await play([cardFlight])
    }

    @MainActor
    private func play(_ cardFlights: [CardFlight]) async {
        guard !reduceMotion else { return }
        flightProgress = 0
        flights = cardFlights
        if localMove != nil { localPhase = .flying }
        // Give SwiftUI a display pass at the source before changing the progress.
        try? await Task.sleep(nanoseconds: Self.displayInterval)
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: Self.flightDuration)) { flightProgress = 1 }
        try? await Task.sleep(nanoseconds: UInt64(Self.flightDuration * 1_000_000_000) + Self.displayInterval)
    }

    private func resetCardAnimations() {
        localMove = nil
        remoteMoves.removeAll()
        stockDrawQueued = false
        flights = []
        landingTableMove = nil
        selectedTableSources.removeAll()
        localPhase = .waiting
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

struct GameView_Previews: PreviewProvider {
    static var viewModel: GameViewModel {
        let viewModel = GameViewModel()
        viewModel.currentPlayer = "b95e86d7-82d5-4444-9322-2a7405f64fb8"
        viewModel.players = [
            Player(name: "Dennis", id: "b95e86d7-82d5-4444-9322-2a7405f64fb8"),
            Player(name: "Kira", id: "64d7f3b7-390e-4948-849e-a8745174db0e"),
            Player(name: "Lily", id: "13c059c6-f4ad-4b05-87ca-2a61390f9042"),
            Player(name: "Brett", id: "eb180f94-a899-4915-b2e8-57b8ea3e6103"),
            Player(name: "Danny", id: "036a85e5-2b00-4cb7-8407-ca4b74ff4c7c"),
            Player(name: "Megan", id: "cf34b6bf-b452-400a-a7f3-d5537d5a73b4")
        ]
        viewModel.levels = [
            "b95e86d7-82d5-4444-9322-2a7405f64fb8": Level(groups: [
                LevelGroup(count: 3, type: .set), LevelGroup(count: 4, type: .run)
            ]),
            "64d7f3b7-390e-4948-849e-a8745174db0e": Level(groups: [
                LevelGroup(count: 3, type: .set), LevelGroup(count: 4, type: .run)
            ]),
            "13c059c6-f4ad-4b05-87ca-2a61390f9042": Level(groups: [
                LevelGroup(count: 3, type: .set), LevelGroup(count: 4, type: .run)
            ]),
            "eb180f94-a899-4915-b2e8-57b8ea3e6103": Level(groups: [
                LevelGroup(count: 3, type: .set), LevelGroup(count: 3, type: .set)
            ]),
            "036a85e5-2b00-4cb7-8407-ca4b74ff4c7c": Level(groups: [
                LevelGroup(count: 3, type: .set), LevelGroup(count: 3, type: .set)
            ]),
            "cf34b6bf-b452-400a-a7f3-d5537d5a73b4": Level(groups: [
                LevelGroup(count: 7, type: .run)
            ])
        ]
        viewModel.connectedPlayers = [
            "036a85e5-2b00-4cb7-8407-ca4b74ff4c7c",
            "13c059c6-f4ad-4b05-87ca-2a61390f9042",
            "b95e86d7-82d5-4444-9322-2a7405f64fb8",
            "eb180f94-a899-4915-b2e8-57b8ea3e6103"
        ]
        viewModel.hand = [
            Card(color: .black, value: .wild),
            Card(color: .black, value: .wild),
            Card(color: .red, value: .one),
            Card(color: .green, value: .four),
            Card(color: .yellow, value: .four),
            Card(color: .blue, value: .eight),
            Card(color: .green, value: .eight),
            Card(color: .green, value: .eleven),
            Card(color: .yellow, value: .twelve),
            Card(color: .black, value: .skip)
        ]
        viewModel.handCounts = [
            "036a85e5-2b00-4cb7-8407-ca4b74ff4c7c": 10,
            "13c059c6-f4ad-4b05-87ca-2a61390f9042": 10,
            "64d7f3b7-390e-4948-849e-a8745174db0e": 10,
            "b95e86d7-82d5-4444-9322-2a7405f64fb8": 10,
            "cf34b6bf-b452-400a-a7f3-d5537d5a73b4": 2,
            "eb180f94-a899-4915-b2e8-57b8ea3e6103": 10
        ]
        viewModel.newCard = Card(color: .blue, value: .three)
        viewModel.remainingPlayers = [
            "036a85e5-2b00-4cb7-8407-ca4b74ff4c7c",
            "13c059c6-f4ad-4b05-87ca-2a61390f9042",
            "64d7f3b7-390e-4948-849e-a8745174db0e",
            "b95e86d7-82d5-4444-9322-2a7405f64fb8",
            "cf34b6bf-b452-400a-a7f3-d5537d5a73b4",
            "eb180f94-a899-4915-b2e8-57b8ea3e6103"
        ]
        viewModel.scores = [
            Score(level: 11, playerId: "b95e86d7-82d5-4444-9322-2a7405f64fb8", points: 200),
            Score(level: 10, playerId: "036a85e5-2b00-4cb7-8407-ca4b74ff4c7c", points: 45),
            Score(level: 9, playerId: "13c059c6-f4ad-4b05-87ca-2a61390f9042", points: 120),
            Score(level: 8, playerId: "64d7f3b7-390e-4948-849e-a8745174db0e", points: 165),
            Score(level: 8, playerId: "cf34b6bf-b452-400a-a7f3-d5537d5a73b4", points: 240),
            Score(level: 7, playerId: "eb180f94-a899-4915-b2e8-57b8ea3e6103", points: 285)
        ]
        viewModel.table = [
            "cf34b6bf-b452-400a-a7f3-d5537d5a73b4": [
                [
                    Card(color: .black, value: .wild),
                    Card(color: .green, value: .three),
                    Card(color: .blue, value: .three)
                ],
                [
                    Card(color: .red, value: .one),
                    Card(color: .yellow, value: .one),
                    Card(color: .yellow, value: .one),
                    Card(color: .green, value: .one),
                    Card(color: .yellow, value: .one),
                    Card(color: .green, value: .one),
                    Card(color: .yellow, value: .one),
                    Card(color: .green, value: .one),
                    Card(color: .yellow, value: .one),
                    Card(color: .green, value: .one),
                    Card(color: .yellow, value: .one),
                    Card(color: .green, value: .one),
                    Card(color: .green, value: .one),
                    Card(color: .red, value: .one)
                ]
            ]
        ]
        viewModel.tempTable = [
            1: [
                Card(color: .red, value: .one),
                Card(color: .yellow, value: .two),
                Card(color: .green, value: .three),
                Card(color: .blue, value: .four),
                Card(color: .black, value: .five),
                Card(color: .red, value: .six),
                Card(color: .yellow, value: .seven),
                Card(color: .green, value: .eight),
                Card(color: .blue, value: .nine),
                Card(color: .black, value: .ten),
                Card(color: .red, value: .eleven),
                Card(color: .yellow, value: .twelve)
            ]
        ]
//        viewModel.roundWinner = Player(name: "Dennis", id: "b95e86d7-82d5-4444-9322-2a7405f64fb8")
        return viewModel
    }
    
    static var previews: some View {
        GameView()
            .environmentObject(viewModel)
    }
}
