@file:OptIn(kotlinx.cinterop.ExperimentalForeignApi::class)

package com.yeonsik.fitnessapp.feature.workout.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.UIKitInteropInteractionMode
import androidx.compose.ui.viewinterop.UIKitInteropProperties
import androidx.compose.ui.viewinterop.UIKitView
import kotlinx.cinterop.ObjCAction
import platform.CoreGraphics.CGRectMake
import platform.Foundation.NSSelectorFromString
import platform.UIKit.*
import platform.darwin.NSObject

@Composable
internal actual fun WorkoutNoteInput(value: String, edit: (String) -> Unit, title: String, placeholder: String,
                                     enabled: Boolean, error: Boolean, support: String, tag: String) {
    val publish by rememberUpdatedState(edit)
    val listener = remember { object : NSObject(), UITextViewDelegateProtocol {
        override fun textViewDidChange(textView: UITextView) { publish(textView.text()) }
    } }
    val border = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.outline
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(placeholder, style = MaterialTheme.typography.bodySmall)
        UIKitView(factory = {
            val field = object : UITextView(CGRectMake(0.0, 0.0, 0.0, 0.0), null) {
                @ObjCAction fun finishEditing() { resignFirstResponder() }
            }
            field.apply {
                setDelegate(listener)
                adjustsFontForContentSizeCategory = true
                setFont(UIFont.preferredFontForTextStyle(UIFontTextStyleBody))
                setTextColor(UIColor.labelColor)
                backgroundColor = UIColor.clearColor
                setInputAccessoryView(UIButton(frame = CGRectMake(0.0, 0.0, 320.0, 44.0)).also { button ->
                    button.setTitle("입력 완료", forState = UIControlStateNormal)
                    button.setTitleColor(UIColor.systemBlueColor, forState = UIControlStateNormal)
                    button.backgroundColor = UIColor.secondarySystemBackgroundColor
                    button.addTarget(this, NSSelectorFromString(field::finishEditing.name), UIControlEventTouchUpInside)
                })
            }
        }, modifier = Modifier.fillMaxWidth().height(112.dp).border(1.dp, border, RoundedCornerShape(6.dp)).testTag(tag),
            properties = UIKitInteropProperties(interactionMode = UIKitInteropInteractionMode.NonCooperative,
                isNativeAccessibilityEnabled = true), update = { field ->
                field.setEditable(enabled)
                field.accessibilityLabel = title
                if (field.text() != value) field.setText(value)
            })
        Text(support, style = MaterialTheme.typography.bodySmall,
            color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
