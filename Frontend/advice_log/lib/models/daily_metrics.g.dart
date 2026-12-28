// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'daily_metrics.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class DailyMetricsAdapter extends TypeAdapter<DailyMetrics> {
  @override
  final int typeId = 3;

  @override
  DailyMetrics read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return DailyMetrics(
      day: fields[0] as String,
      steps: fields[1] as int?,
      activeEnergyKcal: fields[2] as double?,
      activeMinutes: fields[3] as int?,
      sleepMinutes: fields[4] as int?,
      restingHeartRate: fields[5] as double?,
      hrvMs: fields[6] as double?,
      weightKg: fields[7] as double?,
      systolic: fields[8] as double?,
      diastolic: fields[9] as double?,
      bloodOxygen: fields[10] as double?,
      respiratoryRate: fields[11] as double?,
      workouts: fields[12] == null
          ? const []
          : (fields[12] as List).cast<String>(),
      sources: fields[13] == null
          ? const []
          : (fields[13] as List).cast<String>(),
    );
  }

  @override
  void write(BinaryWriter writer, DailyMetrics obj) {
    writer
      ..writeByte(14)
      ..writeByte(0)
      ..write(obj.day)
      ..writeByte(1)
      ..write(obj.steps)
      ..writeByte(2)
      ..write(obj.activeEnergyKcal)
      ..writeByte(3)
      ..write(obj.activeMinutes)
      ..writeByte(4)
      ..write(obj.sleepMinutes)
      ..writeByte(5)
      ..write(obj.restingHeartRate)
      ..writeByte(6)
      ..write(obj.hrvMs)
      ..writeByte(7)
      ..write(obj.weightKg)
      ..writeByte(8)
      ..write(obj.systolic)
      ..writeByte(9)
      ..write(obj.diastolic)
      ..writeByte(10)
      ..write(obj.bloodOxygen)
      ..writeByte(11)
      ..write(obj.respiratoryRate)
      ..writeByte(12)
      ..write(obj.workouts)
      ..writeByte(13)
      ..write(obj.sources);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DailyMetricsAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
