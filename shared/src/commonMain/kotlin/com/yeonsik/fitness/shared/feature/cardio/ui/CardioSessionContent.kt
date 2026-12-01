package com.yeonsik.fitness.shared.feature.cardio.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.yeonsik.fitness.shared.feature.cardio.model.CardioSessionSnapshot
import com.yeonsik.fitnessapp.core.ui.*

/** Common record facts adapt to available values rather than assuming every activity collects GPS. */
@Composable
fun CardioSessionFacts(session: CardioSessionSnapshot, elapsedSeconds: Int) {
    FitnessFactRow(
        first = { FitnessFactCard("시간", CardioDisplay.formatElapsed(elapsedSeconds), "운동 시간") },
        second = { FitnessFactCard("평균 심박수",
            if (CardioDisplay.hasAverageHeartRate(session.averageHeartRateBpm))
                "${CardioDisplay.formatAverageHeartRate(session.averageHeartRateBpm)} bpm" else "미측정",
            "직접 입력 · 선택") }
    )
    if (session.usesGps || session.canInputManualDistance) {
        val distance = session.recordedDistanceMeters
        val source = if (session.usesGps) "GPS 기준" else "기구 표시값 · 직접 입력"
        FitnessFactRow(
            first = { FitnessFactCard("거리",
                if (distance != null && (!session.usesGps || session.acceptedPointCount > 0))
                    "${CardioDisplay.formatDistanceKilometers(distance)} km" else "미측정", source) },
            second = { FitnessFactCard("평균 페이스",
                CardioDisplay.paceLabel(elapsedSeconds, distance ?: 0.0), source) }
        )
        FitnessFactCard("평균 속도", CardioDisplay.speedLabel(elapsedSeconds, distance ?: 0.0), source)
    }
}

@Composable
fun CardioRecordingActions(status: String, onPause: () -> Unit, onResume: () -> Unit,
                          onHeartRate: () -> Unit, onFinish: () -> Unit, enabled: Boolean = true) {
    if (status == CardioSessionSnapshot.STATUS_TRACKING) {
        FitnessButton(onClick = onPause, Modifier.fillMaxWidth(), enabled = enabled) { Text("일시정지") }
    } else if (status == CardioSessionSnapshot.STATUS_PAUSED) {
        FitnessButton(onClick = onResume, Modifier.fillMaxWidth(), enabled = enabled) { Text("계속") }
    }
    if (status != CardioSessionSnapshot.STATUS_COMPLETED) {
        FitnessOutlinedButton(onClick = onHeartRate, Modifier.fillMaxWidth(), enabled = enabled) {
            Text("평균 심박수")
        }
        FitnessButton(onClick = onFinish, Modifier.fillMaxWidth(), enabled = enabled) { Text("완료") }
    }
}
