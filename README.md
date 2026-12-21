# JustNameplateThreat

Shows your threat to the left of every enemy nameplate in **World of Warcraft: Forever**, with the same value as the Target Frame.

## Features

- **Same number as the Target Frame**: your threat compared to the tank's, or your lead over the second in threat while you have aggro. Nothing is shown when there is no threat.
- **Same colors as the Target Frame** (default): gray for low threat, yellow when you are above the current target, orange when you are losing aggro, red when you have it. If you are a tank, orange while you do not have aggro.
- **Colors for your role**, if you turn the Target Frame colors off:

| Mode | Green | Yellow | Red |
|---|---|---|---|
| **Dps/Healer** | up to 60% | from 75% | just before you pull aggro (105% in melee range, 125% at range), and while you have aggro |
| **Tank** | from 100% up | 90% to 75% | 50% or less, and while you do not have aggro |

Colors fade between these values. In Dps/Healer mode 0% is always green.

On enemies whose exact threat the game hides from addons, such as some bosses, the color follows the game's threat state instead.

## Settings

Options → AddOns → JustNameplateThreat. No chat commands needed.

| Setting | Description |
|---|---|
| Use the Target Frame colors | On by default. Turn it off to use the colors of the default mode. |
| Default mode | Dps/Healer (default) or Tank. If you have a role assigned inside an instance, that role is used instead. |
| Text size | From 8 to 32, 12 by default. |
