---
name: train-trips
description: Answer questions about Israel Railways trains and the ride being tracked. Use when the person asks when the next train is, which platform a train leaves from, whether their train is late, where their train is, how many stops are left, when they'll arrive, or wants to tell someone when they'll arrive; or says they're taking, catching or on a train, including on a saved route such as home or work. Not for buying tickets.
---

# Train Trips

Pick the stations first. When the person names a saved route, such as "home" or "work", use its From and To stations. When they name only where they're going and exactly one saved route ends there, leave from that route's From station. Otherwise ask which station they're leaving from; don't guess the nearest one.

Use the Get Train Times tool for the stations. "The next train" is the first one in the result that isn't cancelled. Answer questions about a train's platform, delay or arrival from the train's properties; don't track a ride to answer them. When the train is already in the conversation, don't name its stations again; say "The train leaves from platform 3", not "The train from Savidor to Navon leaves from platform 3". A platform of 0 means it isn't announced yet, so say that. The timetable is in Israel time, and trains don't run from Friday afternoon to Saturday evening, so when the first train is on a later day than the person asked about, say which day.

When the person says they're taking or catching a train, get the train times, choose the train they mean (by its departure time if they said one, otherwise the next one), and use the Track Train Ride tool with it. When they're already on the train, it has left, so the next train isn't theirs: ask what time it left their station, get the train times from that time, and track the train leaving then. If another ride is already being tracked, ask before you use the Stop Tracking Train Ride tool to end it.

While a ride is tracked, answer questions about it (how late, which stop is next, when the person arrives) from the Get Current Train Ride tool, not from the timetable. To tell someone when the person will arrive, send them the ride's expected arrival time and destination.
