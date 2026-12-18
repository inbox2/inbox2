package com.inbox2.app.ui.components

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.inbox2.app.engine.EngineModel
import com.inbox2.app.model.Message
import com.inbox2.app.theme.AppFont
import com.inbox2.app.theme.Space
import com.inbox2.app.theme.theme

/** The words an unsubscribe footer carries (same list as the engine's scan). */
private val UNSUBSCRIBE_FOOTER = Regex("unsubscribe|uitschrijven|afmelden|opt[- ]out|abmelden|sabonner", RegexOption.IGNORE_CASE)

/** The newest mail from someone else with an unsubscribe footer: the engine reads
 *  the sender's unsubscribe route from it. Shared by the inbox row and the reader. */
internal fun newsletterIn(messages: List<Message>): Message? =
    messages.lastOrNull { it.isInbound && !it.isDraft && UNSUBSCRIBE_FOOTER.containsMatchIn((it.bodyHTML ?: "") + (it.bodyPlain ?: "")) }

/** Where an unsubscribe goes when the engine could not finish it: a web page opens in the
 *  in-app browser, a mailto: in the mail app. False when there is no link: show the dialog. */
internal fun openUnsubscribeLink(out: EngineModel.Unsubscribed, ctx: android.content.Context, onOpenUrl: (String) -> Unit): Boolean {
    val link = out.link ?: return false
    if (out.status == "done") return false
    if (link.startsWith("http")) onOpenUrl(link)
    else runCatching { ctx.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(link))) }
    return true
}

/** How an unsubscribe ended, with the steps taken. Delete removes the mail it came from. */
@Composable
fun UnsubscribedDialog(out: EngineModel.Unsubscribed, onDelete: () -> Unit, onDismiss: () -> Unit) {
    val p = theme
    AlertDialog(
        onDismissRequest = onDismiss, containerColor = p.bgElevated,
        title = { Text(if (out.status == "done") "Unsubscribed" else out.detail, color = p.textPrimary, style = AppFont.md) },
        text = { Text(out.steps.joinToString("\n"), color = p.textSecondary, style = AppFont.sm) },
        confirmButton = {
            Row {
                Text("Delete", color = p.accentDanger, style = AppFont.md, modifier = Modifier.padding(Space.s2).noRippleClickable { onDelete(); onDismiss() })
                Text("OK", color = p.accentViolet, style = AppFont.md, modifier = Modifier.padding(Space.s2).noRippleClickable(onClick = onDismiss))
            }
        },
    )
}
