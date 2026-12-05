Feature: License pane in Settings
  One pane says where the install stands — days left, expired, or owned —
  takes the key from the purchase email, and points at the checkout while
  there is anything left to sell. It behaves as Tack's License pane does.

  Scenario: Settings shows license state and takes a key
    Given the license pane during a trial
    Then it shows the days remaining and takes a key

  Scenario: The trial and expired states offer the purchase page
    Given the license pane after expiry
    Then it offers the purchase page
    And choosing it opens the checkout

  Scenario: A licensed install is thanked, not sold to
    Given the license pane for a licensed install
    Then it thanks the owner and hides the sales pitch

  Scenario: A key the store accepts licenses the app from the pane
    Given the license pane during a trial
    When a key the store accepts is activated in the pane
    Then it thanks the owner and hides the sales pitch
    And the status menu is told the license changed

  Scenario: A key the store refuses is answered with the store's reason
    Given the license pane during a trial
    When a key the store refuses is activated in the pane
    Then the pane shows the store's reason and still takes a key

  Scenario: A store that cannot be reached leaves the pane ready to try again
    Given the license pane during a trial
    When a key is activated in the pane while the store cannot be reached
    Then the pane says the store could not be reached and still takes a key

  Scenario: Deactivating forgets the license on this Mac
    Given the license pane for a licensed install
    When this Mac is deactivated in the pane
    Then the pane is back to the trial and takes a key
    And the status menu is told the license changed
