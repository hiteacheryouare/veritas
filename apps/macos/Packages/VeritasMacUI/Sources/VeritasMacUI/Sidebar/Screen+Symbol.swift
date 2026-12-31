import VeritasKit

extension Screen {
	var symbol: String {
		switch self {
		case .budget: "envelope"
		case .wallet: "wallet.bifold"
		case .accounts: "building.columns"
		case .bills: "calendar"
		case .automations: "gearshape.arrow.triangle.2.circlepath"
		case .rules: "list.bullet.indent"
		case .goals: "target"
		case .magicMoney: MagicMoneyWords.symbol
		case .reports, .netProfit, .sankey, .statements, .tax, .wrapped: "chart.bar"
		case .forecast, .whatIfs: "chart.line.uptrend.xyaxis"
		case .settings: "slider.horizontal.3"
		}
	}
}
