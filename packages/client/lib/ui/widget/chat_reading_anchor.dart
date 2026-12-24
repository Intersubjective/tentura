/// Where a reader left a chat: the top of the row of the message with id
/// `messageId` sat `offset` logical pixels below the top of the message list
/// viewport.
typedef ChatReadingAnchor = ({String messageId, double offset});
