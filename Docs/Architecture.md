# Rally architecture

Rally uses one application target, two simulator test targets and a folder-backed Xcode project. The outer Rally directory is the Git repository. The inner Rally directory contains sources and resources for the app. Xcode synchronizes it with the project navigator.

## Where to make a change

| Change | Start here |
| --- | --- |
| Add an alert format | [BankAlertParser](../Rally/Domain/Services/BankAlertParser.swift) |
| Decide whether an alert should enter review | [RecordTransaction](../Rally/Domain/UseCases/RecordTransaction.swift) |
| Change how a saved merchant rule is applied | [Categorization](../Rally/Domain/Services/Categorization.swift) |
| Link a refund or match two sides of a transfer | [TransactionReconciliation](../Rally/Domain/Services/TransactionReconciliation.swift) |
| Change rounding or settlement order | [Settlement](../Rally/Domain/Services/Settlement.swift) and [BillRecipe](../Rally/Domain/Entities/BillRecipe.swift) |
| Calculate a monthly spending breakdown | [SpendingReport](../Rally/Data/Queries/SpendingReport.swift) |
| Change a dashboard value | [HomeViewModel](../Rally/Presentation/ViewModels/HomeViewModel.swift) |
| Add a tab | [AppRouter](../Rally/App/AppRouter.swift) and [RootTabView](../Rally/Presentation/Navigation/RootTabView.swift) |
| Change a Shortcuts action or PDF layout | [Platform](../Rally/Platform/) |
| Update colors | [RallyTheme](../Rally/Presentation/DesignSystem/RallyTheme.swift) and [Assets](../Rally/Resources/Assets.xcassets/) |

## From alert to purchase

1. The Shortcuts intent or manual import screen supplies alert text, source and a model context.
2. [AppContainer](../Rally/App/AppContainer.swift) connects the recording use case to the SwiftData repository. Demo mode supplies its own context.
3. The parser produces a plain BankTransaction. The use case rejects sensitive messages and sends eligible unsupported alerts to review.
4. [SwiftDataTransactionRepository](../Rally/Data/Repositories/SwiftDataTransactionRepository.swift) maps the draft to a payment, resolves an account, checks existing references and applies merchant rules. A valid payment from an unknown payee is saved immediately. A later exact match can add a second source without a second purchase.
5. The repository commits the changes together. A failed save rolls back and propagates the error. The app decides whether to send a review notification.
6. SwiftUI queries refresh. Home and Activity derive their displayed values from the current payments through their view models.

## Boundaries

Domain uses Foundation and the Foundation-only helpers in Shared. It owns financial rules and the TransactionRepository contract. Data supplies the implementation, the six SwiftData models, backup mappings and queries. Platform contains App Intents, local authentication, local notifications and PDF generation. App assembles these pieces. Presentation contains SwiftUI views by feature, view models, route handling, components and the theme. Resources contains the asset catalog.

These boundaries are enforced by convention in a single Swift module. Existing editors and report queries still work directly with SwiftData objects to preserve observation, stored relationships and transaction behavior. Only add a repository contract when a use case needs it.

## Verification

Select an iPhone simulator and press **⌘U** with the Rally scheme. The tests use synthetic data. The UI test passes the debug simulator flag `-RallyUITests` to start with an in-memory wallet.

Run the following from the repository root to check the domain in isolation and exercise compatibility with the original database.

```sh
xcrun swiftc -enable-bare-slash-regex -typecheck $(find Rally/Domain Rally/Shared -name '*.swift')
./Tools/check-upgrade.sh
```

The upgrade tool requires Git checkpoint `7b4fb2a`. It builds the old and current models under the same Swift module name. It seeds a temporary database with synthetic data, reopens it with the current code, compares all six sets of records and repeats the comparison after restoring the old JSON backup. No simulator or phone storage is read.

## Storage compatibility

Preserve the app bundle ID, signing team, internal Swift module name `Wallet`, default store location and stored model identities. The persisted classes are Payment, PayeeRule, SplitGroup, WalletAccount, SpendingCategory and WalletRecord. Keep historical group member order, category keys and amounts in integer paise. The RecordBankAlert intent and its input types remain stable for existing Shortcuts.

For schema changes, plan and test a migration before shipping. Never recover from a failed store open by automatically deleting the ledger.
