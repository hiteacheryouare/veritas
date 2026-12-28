/// Every design, in the order the picker shows them.
public enum CardDesigns {
	public static let all: [CardDesign] = [
		FoodAndDrinkCards.all, FunAndHobbiesCards.all, ShoppingCards.all, OccasionCards.all,
		EverydayCards.all, CreditCards.all, CreditPrintCards.all, TransitCards.all, TransitPrintCards.all, TransitPassCards.all, PatternCards.all
	].flatMap(\.self)
}
