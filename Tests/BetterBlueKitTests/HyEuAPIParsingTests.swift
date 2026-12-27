//
//  HyEuAPIParsingTests.swift
//  BetterBlueKit
//
//  Tests for Hyundai EU API client functionality
//
//

import Foundation
import Testing
@testable import BetterBlueKit

// MARK: - Sample JSON Data

/// Sample Kia API JSON responses for documentation and testing reference
enum HyEuSampleJSON {

    /// Sample vehicle status response from Hyundai EU API for Gen5W
    static let vehicleStatusGen5W = """
    {
      "resMsg": {
        "vehicleStatusInfo": {
          "vehicleLocation": {
            "coord": {
              "lat": 51.181234,
              "lon": 5.541234,
              "alt": 0,
              "type": 0
            },
            "head": 181,
            "speed": {
              "value": 0,
              "unit": 0
            },
            "accuracy": {
              "hdop": 0,
              "pdop": 0
            },
            "time": "20260517161030"
          },
          "vehicleStatus": {
            "airCtrlOn": false,
            "engine": true,
            "doorLock": true,
            "doorOpen": {
              "frontLeft": 0,
              "frontRight": 0,
              "backLeft": 0,
              "backRight": 0
            },
            "trunkOpen": false,
            "airTemp": {
              "value": "02H",
              "unit": 0,
              "hvacTempType": 1
            },
            "defrost": false,
            "acc": false,
            "evStatus": {
              "batteryCharge": true,
              "batteryStatus": 34,
              "batteryPlugin": 2,
              "remainTime2": {
                "etc1": {
                  "value": 20,
                  "unit": 1
                },
                "etc2": {
                  "value": 1180,
                  "unit": 1
                },
                "etc3": {
                  "value": 275,
                  "unit": 1
                },
                "atc": {
                  "value": 275,
                  "unit": 1
                }
              },
              "drvDistance": [
                {
                  "rangeByFuel": {
                    "evModeRange": {
                      "value": 140,
                      "unit": 1
                    },
                    "totalAvailableRange": {
                      "value": 140,
                      "unit": 1
                    }
                  },
                  "type": 2
                }
              ],
              "reservChargeInfos": {
                "reservChargeInfo": {
                  "reservChargeInfoDetail": {
                    "reservInfo": {
                      "day": [9],
                      "time": {
                        "time": "1200",
                        "timeSection": 0
                      }
                    },
                    "reservChargeSet": false,
                    "reservFatcSet": {
                      "defrost": false,
                      "airTemp": {
                        "value": "00H",
                        "unit": 0,
                        "hvacTempType": 1
                      },
                      "airCtrl": 0,
                      "heating1": 0
                    }
                  }
                },
                "offpeakPowerInfo": {
                  "offPeakPowerTime1": {
                    "starttime": {
                      "time": "1200",
                      "timeSection": 0
                    },
                    "endtime": {
                      "time": "1200",
                      "timeSection": 0
                    }
                  },
                  "offPeakPowerFlag": 0
                },
                "reserveChargeInfo2": {
                  "reservChargeInfoDetail": {
                    "reservInfo": {
                      "day": [9],
                      "time": {
                        "time": "1200",
                        "timeSection": 0
                      }
                    },
                    "reservChargeSet": false,
                    "reservFatcSet": {
                      "defrost": false,
                      "airTemp": {
                        "value": "00H",
                        "unit": 0,
                        "hvacTempType": 0
                      },
                      "airCtrl": 0,
                      "heating1": 0
                    }
                  }
                },
                "reservFlag": 0,
                "ect": {
                  "start": {
                    "day": 9,
                    "time": {
                      "time": "1959",
                      "timeSection": 1
                    }
                  },
                  "end": {
                    "day": 9,
                    "time": {
                      "time": "1959",
                      "timeSection": 1
                    }
                  }
                },
                "targetSOClist": [
                  {
                    "targetSOClevel": 80,
                    "dte": {
                      "rangeByFuel": {
                        "evModeRange": {
                          "value": 343,
                          "unit": 1
                        },
                        "totalAvailableRange": {
                          "value": 343,
                          "unit": 1
                        }
                      },
                      "type": 2
                    },
                    "plugType": 0
                  },
                  {
                    "targetSOClevel": 100,
                    "dte": {
                      "rangeByFuel": {
                        "evModeRange": {
                          "value": 439,
                          "unit": 1
                        },
                        "totalAvailableRange": {
                          "value": 439,
                          "unit": 1
                        }
                      },
                      "type": 2
                    },
                    "plugType": 1
                  }
                ]
              },
              "chargePortDoorOpenStatus": 2,
              "batteryPreconditioning": false,
              "batterySoh": 0,
              "batteryPower": {
                "batteryFstChrgPower": 0,
                "batteryStndChrgPower": 0,
                "batteryDischrgPower": 0
              }
            },
            "ign3": false,
            "hoodOpen": false,
            "transCond": true,
            "steerWheelHeat": 0,
            "sideBackWindowHeat": 0,
            "tirePressureLamp": {
              "tirePressureLampAll": 0,
              "tirePressureLampFL": 1,
              "tirePressureLampFR": 0,
              "tirePressureLampRL": 0,
              "tirePressureLampRR": 0
            },
            "battery": {
              "batSoc": 87,
              "batState": 0,
              "sjbDeliveryMode": 1,
              "batSignalReferenceValue": {
                "batWarning": 65
              },
              "powerAutoCutMode": 2
            },
            "lampWireStatus": {
              "stopLamp": {
                "leftLamp": false,
                "rightLamp": false
              },
              "headLamp": {
                "headLampStatus": false,
                "leftLowLamp": false,
                "rightLowLamp": false,
                "leftHighLamp": false,
                "rightHighLamp": false,
                "leftBifuncLamp": false,
                "rightBifuncLamp": false
              },
              "turnSignalLamp": {
                "leftFrontLamp": false,
                "rightFrontLamp": false,
                "leftRearLamp": false,
                "rightRearLamp": false
              }
            },
            "smartKeyBatteryWarning": false,
            "washerFluidStatus": false,
            "breakOilStatus": false,
            "sleepModeCheck": true,
            "time": "20260517161031",
            "remoteWaitingTimeAlert": {
              "remoteControlAvailable": 1,
              "remoteControlWaitingTime": 168,
              "elapsedTime": "00:03:13"
            },
            "systemCutOffAlert": 0,
            "tailLampStatus": 0,
            "hazardStatus": 0
          },
          "odometer": {
            "value": 59970.5,
            "unit": 1
          }
        }
      }
    }
    """

    /// Sample vehicle status response from Hyundai EU API for Gen5W
    static let vehicleStatusCCNC = """
    {
      "retCode" : "S",
      "resCode" : "0000",
      "resMsg" : {
        "ServiceNo" : "RVS-K",
        "state" : {
          "Vehicle" : {
            "RemoteControl" : {
              "SleepMode" : 1
            },
            "Electronics" : {
              "Battery" : {
                "Charging" : {
                  "WarningLevel" : 65
                },
                "PowerStateAlert" : {
                  "ClassC" : 2
                },
                "SensorReliability" : 0,
                "Level" : 78,
                "Auxiliary" : {
                  "FailWarning" : 0
                }
              },
              "PowerSupply" : {
                "Accessory" : 0,
                "Ignition3" : 0,
                "Ignition1" : 0
              },
              "AutoCut" : {
                "PowerMode" : 2,
                "BatteryPreWarning" : 0,
                "DeliveryMode" : 2
              },
              "FOB" : {
                "LowBattery" : 0
              }
            },
            "Version" : "CCU2026051614214901",
            "Body" : {
              "Lights" : {
                "Hazard" : {
                  "Alert" : 0
                },
                "TailLamp" : {
                  "Alert" : 0
                },
                "Rear" : {
                  "Left" : {
                    "TurnSignal" : {
                      "Warning" : 0
                    },
                    "StopLamp" : {
                      "Warning" : 0
                    }
                  },
                  "Right" : {
                    "TurnSignal" : {
                      "Warning" : 0
                    },
                    "StopLamp" : {
                      "Warning" : 0
                    }
                  }
                },
                "Front" : {
                  "Left" : {
                    "Low" : {
                      "Warning" : 0
                    },
                    "TurnSignal" : {
                      "Warning" : 0,
                      "LampState" : 0
                    },
                    "High" : {
                      "Warning" : 0
                    }
                  },
                  "Right" : {
                    "Low" : {
                      "Warning" : 0
                    },
                    "TurnSignal" : {
                      "Warning" : 0,
                      "LampState" : 0
                    },
                    "High" : {
                      "Warning" : 0
                    }
                  },
                  "HeadLamp" : {
                    "SystemWarning" : 0
                  }
                },
                "DischargeAlert" : {
                  "State" : 0
                }
              },
              "Trunk" : {
                "Open" : 1
              },
              "Windshield" : {
                "Rear" : {
                  "Defog" : {
                    "State" : 0
                  }
                },
                "Front" : {
                  "Heat" : {
                    "State" : 0
                  },
                  "Defog" : {
                    "State" : 0
                  },
                  "WasherFluid" : {
                    "LevelLow" : 0
                  }
                }
              },
              "Hood" : {
                "Frunk" : {
                  "Fault" : 0
                },
                "Open" : 0
              }
            },
            "Location" : {
              "Offset" : 2,
              "Version" : "HU2026033012161201",
              "GeoCoord" : {
                "Latitude" : 50.803116000000002,
                "Longitude" : 10.117241000000001,
                "Type" : 0,
                "Altitude" : 0
              },
              "Date" : "20260330101612.893",
              "Heading" : 275.10000610351562,
              "Speed" : {
                "Unit" : 0,
                "Value" : 0
              },
              "TimeStamp" : {
                "Day" : 30,
                "Mon" : 3,
                "Year" : 2026,
                "Hour" : 12,
                "Min" : 16,
                "Sec" : 12
              },
              "Servicestate" : 0
            },
            "Cabin" : {
              "SteeringWheel" : {
                "Heat" : {
                  "State" : 0,
                  "RemoteControl" : {
                    "Step" : 0
                  }
                }
              },
              "HVAC" : {
                "Vent" : {
                  "FineDust" : {
                    "State" : 0,
                    "Level" : 0
                  },
                  "AirCleaning" : {
                    "Indicator" : 1,
                    "SymbolColor" : 0
                  }
                },
                "Temperature" : {
                  "RangeType" : 1
                },
                "Row1" : {
                  "Driver" : {
                    "Blower" : {
                      "SpeedLevel" : 0
                    },
                    "Temperature" : {
                      "Value" : "OFF",
                      "Unit" : 0
                    }
                  }
                }
              },
              "Window" : {
                "Row2" : {
                  "Left" : {
                    "Open" : 0,
                    "OpenLevel" : 0
                  },
                  "Right" : {
                    "Open" : 0,
                    "OpenLevel" : 0
                  }
                },
                "Row1" : {
                  "Driver" : {
                    "Open" : 0,
                    "OpenLevel" : 0
                  },
                  "Passenger" : {
                    "Open" : 0,
                    "OpenLevel" : 0
                  }
                }
              },
              "Door" : {
                "Row2" : {
                  "Left" : {
                    "Open" : 1,
                    "Lock" : 0
                  },
                  "Right" : {
                    "Open" : 0,
                    "Lock" : 0
                  }
                },
                "Row1" : {
                  "Passenger" : {
                    "Open" : 0,
                    "Lock" : 0
                  },
                  "Driver" : {
                    "Open" : 0,
                    "Lock" : 0
                  }
                }
              },
              "Seat" : {
                "Row2" : {
                  "Left" : {
                    "Climate" : {
                      "State" : 2
                    },
                    "ArmRest" : {
                      "Heat" : 0
                    }
                  },
                  "Right" : {
                    "ArmRest" : {
                      "Heat" : 0
                    },
                    "Climate" : {
                      "State" : 2
                    }
                  }
                },
                "Row1" : {
                  "Driver" : {
                    "ArmRest" : {
                      "Heat" : 0
                    },
                    "Climate" : {
                      "State" : 2
                    }
                  },
                  "Passenger" : {
                    "ArmRest" : {
                      "Heat" : 0
                    },
                    "Climate" : {
                      "State" : 2
                    }
                  }
                }
              },
              "RestMode" : {
                "State" : 0
              }
            },
            "Offset" : "1",
            "Green" : {
              "Electric" : {
                "SmartGrid" : {
                  "VehicleToLoad" : {
                    "DischargeLimitation" : {
                      "DTE" : 94,
                      "RemainTime" : 0,
                      "SoC" : 20
                    }
                  },
                  "VehicleToGrid" : {
                    "Mode" : 0
                  },
                  "RealTimePower" : 0
                }
              },
              "EnergyInformation" : {
                "DTE" : {
                  "Invalid" : 0
                }
              },
              "Reservation" : {
                "OffPeakTime" : {
                  "EndMin" : 70,
                  "StartMin" : 70,
                  "Mode" : 0,
                  "EndHour" : 31,
                  "StartHour" : 31
                },
                "Departure" : {
                  "Schedule1" : {
                    "Enable" : 0,
                    "Fri" : 0,
                    "Sat" : 1,
                    "Tue" : 0,
                    "Mon" : 0,
                    "Thu" : 0,
                    "Wed" : 0,
                    "Sun" : 0,
                    "Min" : 40,
                    "Hour" : 9
                  },
                  "Schedule2" : {
                    "Mon" : 0,
                    "Wed" : 0,
                    "Sat" : 0,
                    "Hour" : 12,
                    "Min" : 0,
                    "Thu" : 0,
                    "Tue" : 0,
                    "Climate" : {
                      "Defrost" : 0,
                      "TemperatureHex" : "14",
                      "Temperature" : "24.0"
                    },
                    "Enable" : 0,
                    "Activation" : 1,
                    "Fri" : 0,
                    "Sun" : 0
                  },
                  "Climate" : {
                    "Defrost" : 1,
                    "Activation" : 1,
                    "TemperatureHex" : "0a",
                    "Temperature" : "19.0",
                    "TemperatureUnit" : 0
                  }
                }
              },
              "PlugAndCharge" : {
                "ContractCertificate5" : {
                  "Mon" : 0,
                  "Year" : 0,
                  "CompanyMask" : 0,
                  "State" : 2,
                  "Company" : ""
                },
                "ContractCertificate1" : {
                  "Mon" : 0,
                  "Year" : 0,
                  "CompanyMask" : 0,
                  "State" : 2,
                  "Company" : ""
                },
                "ContractCertificate4" : {
                  "Mon" : 0,
                  "Year" : 0,
                  "CompanyMask" : 0,
                  "State" : 2,
                  "Company" : ""
                },
                "ContractCertificate" : {
                  "Changeable" : 1,
                  "Mode" : 1,
                  "SelectedCert" : 0
                },
                "ContractCertificate3" : {
                  "Mon" : 0,
                  "Year" : 0,
                  "CompanyMask" : 0,
                  "State" : 2,
                  "Company" : ""
                },
                "ContractCertificate2" : {
                  "Mon" : 0,
                  "Year" : 0,
                  "CompanyMask" : 0,
                  "State" : 2,
                  "Company" : ""
                }
              },
              "ChargingDoor" : {
                "State" : 2,
                "ErrorState" : 1
              },
              "DrivingHistory" : {
                "Average" : 15.699999999999999,
                "Unit" : 1
              },
              "PowerConsumption" : {
                "Prediction" : {
                  "Climate" : 0
                }
              },
              "BatteryManagement" : {
                "SoH" : {
                  "Ratio" : 100
                },
                "BatteryRemain" : {
                  "Value" : 160358.39999999999,
                  "Ratio" : 58
                },
                "BatteryCapacity" : {
                  "Value" : 302400
                },
                "BatteryConditioning" : 0,
                "BatteryPreCondition" : {
                  "TemperatureLevel" : 1,
                  "Status" : 0
                }
              },
              "DrivingReady" : 0,
              "ChargingInformation" : {
                "ExpectedTime" : {
                  "StartHour" : 31,
                  "EndMin" : 63,
                  "StartMin" : 63,
                  "EndDay" : 7,
                  "EndHour" : 31,
                  "StartDay" : 7
                },
                "ElectricCurrentLevel" : {
                  "State" : 1
                },
                "ConnectorFastening" : {
                  "State" : 2
                },
                "EstimatedTime" : {
                  "Quick" : 50,
                  "ICCB" : 900,
                  "Standard" : 210
                },
                "SequenceDetails" : 0,
                "Charging" : {
                  "RemainTime" : 30
                },
                "SequenceSubcode" : 0,
                "TargetSoC" : {
                  "Quick" : 80,
                  "Standard" : 100
                },
                "DTE" : {
                  "TargetSoC" : {
                    "Quick" : 505,
                    "Standard" : 505
                  }
                }
              }
            },
            "DrivingReady" : 1,
            "Service" : {
              "ConnectedCar" : {
                "ActiveAlert" : {
                  "Available" : 1
                },
                "RemoteControl" : {
                  "WaitingTime" : 336,
                  "Available" : 1
                }
              }
            },
            "Chassis" : {
              "DrivingMode" : {
                "State" : "Normal"
              },
              "Axle" : {
                "Tire" : {
                  "PressureUnit" : 2,
                  "PressureLow" : 0
                },
                "Row2" : {
                  "Left" : {
                    "Tire" : {
                      "Pressure" : 255,
                      "PressureLow" : 0
                    }
                  },
                  "Right" : {
                    "Tire" : {
                      "Pressure" : 255,
                      "PressureLow" : 0
                    }
                  }
                },
                "Row1" : {
                  "Left" : {
                    "Tire" : {
                      "Pressure" : 255,
                      "PressureLow" : 1
                    }
                  },
                  "Right" : {
                    "Tire" : {
                      "Pressure" : 255,
                      "PressureLow" : 0
                    }
                  }
                }
              },
              "Brake" : {
                "Fluid" : {
                  "Warning" : 0
                }
              }
            },
            "Drivetrain" : {
              "Transmission" : {
                "GearPosition" : 0,
                "ParkingPosition" : 1
              },
              "Odometer" : 10953.1,
              "FuelSystem" : {
                "LowFuelWarning" : 0,
                "DTE" : {
                  "Unit" : 1,
                  "Total" : 277
                },
                "AverageFuelEconomy" : {
                  "Unit" : 5,
                  "Drive" : 0,
                  "AfterRefuel" : 15.699999999999999,
                  "Accumulated" : 18.299999
                },
                "FuelLevel" : 0
              }
            },
            "Date" : "20260516142149.000",
            "ConnectedService" : {
              "OTA" : {
                "ControllerStatus" : 0
              }
            }
          }
        },
        "resCode" : "0000",
        "RetCode" : "S",
        "lastUpdateTime" : "1778941310471"
      },
      "msgId" : "d125a520-536h-11s1-871a-c0369d72898f"
    }
    """

    /// Sample vehicles list response
    static let vehiclesList = """
    {
      "resMsg": {
        "vehicles": [
          {
            "vin": "KNDJ23AU1N7000000",
            "vehicleId": "REG123456",
            "vehicleName": "IONIQ 5",
            "type": "EV",
            "tmuNum": "-",
            "nickname": "IONIQ 5",
            "year": "2022",
            "master": true,
            "carShare": 0,
            "regDate": "2021-07-09 11:53:18.788",
            "detailInfo": {
                "inColor": "NNB",
                "outColor": "M9U",
                "bodyType": "2",
                "prodCarmdlCd": "GI",
                "saleCarmdlCd": "GI",
                "saleCarmdlEnNm": "IONIQ 5"
            },
            "protocolType": 0,
            "ccuCCS2ProtocolSupport": 0
          },
          {
            "regDate" : "2025-06-13 18:16:26.951",
            "protocolType" : 1,
            "vin" : "KNDJ23AU1N7000001",
            "master" : true,
            "ccuCCS2ProtocolSupport" : 1,
            "type" : "EV",
            "carShare" : 0,
            "tmuNum" : "-",
            "vehicleId" : "REG123457",
            "year" : "2025",
            "nickname" : "IONIQ 5",
            "vehicleName" : "IONIQ 5",
            "personalFlag" : "4",
            "detailInfo" : {
              "saleCarmdlCd" : "GI",
              "inColor" : "NNB",
              "outColor" : "R2P",
              "saleCarmdlEnNm" : "IONIQ 5",
              "bodyType" : "2",
              "prodCarmdlCd" : "GI"
            }
          }                   
        ]
      }
    }
    """

    /// Sample error response
    static let parkResponse = """
    {
      "retCode" : "S",
      "resCode" : "0000",
      "resMsg" : {
        "coord" : {
          "lat" : "50.803116000000002",
          "alt" : 0,
          "lon" : "10.117241000000001",
          "type" : 0
        },
        "speed" : {
          "value" : 0,
          "unit" : 0
        },
        "time" : "20260516161413",
        "head" : 275
      },
      "msgId" : "51e28d30-5419-11f1-b2a4-42922fc0513d"
    }
    """
}

// MARK: - Kia API Client Tests

@Suite("Hy API Client Tests")
struct HyEuAPIClientTests {

    @Test("HyEuAPIClient initialization")
    @BetterBlueActor func testHyClientInitialization() {
        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: UUID().uuidString
        )

        let client = HyundaiEuropeAPIClient(configuration: config)

        #expect(client.apiName == "HyundaiEurope")
    }

    // MARK: - Trip summary date handling (BetterBlueKit#46)

    /// `drivingDate` is a floating calendar day. It has to land on that same
    /// day when rendered in ANY device timezone — pinning it to midnight in a
    /// fixed zone silently moved every trip to the previous day for users west
    /// of that zone, which is what #46 fixed.
    @Test("Trip summary day survives rendering in timezones east and west of UTC")
    @BetterBlueActor func testTripSummaryDateIsTimezoneStable() throws {
        let json = """
        {
          "resMsg": {
            "drivingInfoDetail": [
              {
                "drivingDate": "20260728",
                "totalPwrCsp": 5311,
                "motorPwrCsp": 6027,
                "climatePwrCsp": 216,
                "eDPwrCsp": 528,
                "batteryMgPwrCsp": 0,
                "regenPwr": 3785,
                "calculativeOdo": 53
              }
            ]
          }
        }
        """

        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: UUID().uuidString
        )
        let client = HyundaiEuropeAPIClient(configuration: config)
        let vehicle = Vehicle(
            vin: "TESTVIN0000000000",
            regId: "reg",
            model: "IONIQ 5",
            accountId: config.accountId,
            fuelType: .electric,
            generation: 2,
            odometer: Distance(length: 0, units: .kilometers)
        )

        let trips = try client.parseEVTripSummaryResponse(Data(json.utf8), vehicle: vehicle)
        let startDate = try #require(trips.first?.startDate)

        // Check the rendered calendar day across a spread of real offsets,
        // rather than asserting one absolute instant.
        for offsetHours in [-10, -7, -4, 0, 1, 2, 3] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(secondsFromGMT: offsetHours * 3600))
            let parts = calendar.dateComponents([.year, .month, .day], from: startDate)
            #expect(parts.year == 2026, "wrong year at UTC\(offsetHours)")
            #expect(parts.month == 7, "wrong month at UTC\(offsetHours)")
            #expect(parts.day == 28, "drifted off Jul 28 at UTC\(offsetHours)")
        }
    }

    @Test("Malformed drivingDate is skipped rather than fabricated")
    @BetterBlueActor func testTripSummaryRejectsMalformedDate() throws {
        let json = """
        {
          "resMsg": {
            "drivingInfoDetail": [
              {"drivingDate": "notadate", "totalPwrCsp": 100, "calculativeOdo": 5},
              {"drivingDate": "2026072", "totalPwrCsp": 100, "calculativeOdo": 5}
            ]
          }
        }
        """

        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: UUID().uuidString
        )
        let client = HyundaiEuropeAPIClient(configuration: config)
        let vehicle = Vehicle(
            vin: "TESTVIN0000000000",
            regId: "reg",
            model: "IONIQ 5",
            accountId: config.accountId,
            fuelType: .electric,
            generation: 2,
            odometer: Distance(length: 0, units: .kilometers)
        )

        let trips = try client.parseEVTripSummaryResponse(Data(json.utf8), vehicle: vehicle)
        #expect(trips.isEmpty)
    }

    /// `tripTime` is Central European wall-clock time. The case from
    /// BetterBlue#126: a UK account got 0909 on 20 Oct (CEST) for a trip the
    /// official app shows at 08:09 BST — 07:09 UTC.
    @Test("Individual trip times are read as Central European time")
    @BetterBlueActor func testIndividualTripTimeIsCentralEuropean() throws {
        let json = """
        {
          "resMsg": {
            "dayTripList": [
              {
                "tripDay": "20261020",
                "tripList": [
                  {"tripTime": "090900", "tripDrvTime": 24, "tripIdleTime": 7, "tripDist": 8},
                  {"tripTime": "162400", "tripDrvTime": 6, "tripIdleTime": 2, "tripDist": 1}
                ]
              },
              {
                "tripDay": "20261228",
                "tripList": [
                  {"tripTime": "083000", "tripDrvTime": 10, "tripIdleTime": 0, "tripDist": 5}
                ]
              }
            ]
          }
        }
        """

        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: UUID().uuidString
        )
        let client = HyundaiEuropeAPIClient(configuration: config)

        let trips = try client.parseIndividualTripsResponse(Data(json.utf8))
        #expect(trips.count == 3)

        var london = Calendar(identifier: .gregorian)
        london.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        let rendered = trips.map { london.dateComponents([.month, .day, .hour, .minute], from: $0.date) }

        // Summer (CEST → BST) and winter (CET → GMT) are both an hour apart.
        #expect(rendered[0] == DateComponents(month: 10, day: 20, hour: 8, minute: 9))
        #expect(rendered[1] == DateComponents(month: 10, day: 20, hour: 15, minute: 24))
        #expect(rendered[2] == DateComponents(month: 12, day: 28, hour: 7, minute: 30))
    }

}

// MARK: - JSON Format Documentation Tests

@Suite("HY JSON Format Tests")
struct HyJSONFormatTests {

    @Test("Vehicle status JSON is valid")
    func testVehicleStatusJSONValid() throws {
        let dataGen5W = Data(HyEuSampleJSON.vehicleStatusGen5W.utf8)
        let jsonGen5W = try JSONSerialization.jsonObject(with: dataGen5W) as? [String: Any]

        #expect(jsonGen5W != nil)
        // Fixture uses `resMsg` (matching the actual Hyundai EU
        // response envelope and the parser at
        // HyundaiEuropeAPIClient+Parsing.swift). Previously
        // misspelled as `rsMsg` here, so the assertion always
        // failed without flagging a real bug.
        #expect(jsonGen5W?["resMsg"] != nil)
    }

    @Test("HyEuAPIClient parsing")
    @BetterBlueActor func testHyClientParsingGen5W() throws {
        let data = Data(HyEuSampleJSON.vehicleStatusGen5W.utf8)
        let parkData = Data(HyEuSampleJSON.parkResponse.utf8)
        let vehicleData = Data(HyEuSampleJSON.vehiclesList.utf8)
        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: UUID().uuidString
        )

        let client = HyundaiEuropeAPIClient(configuration: config)
        let vehicles:[Vehicle] = try client.parseVehiclesResponse(vehicleData)

        let vehicleStatus = try client.parseVehicleStatusResponse(data, parkData, for: vehicles[0])
        #expect(vehicleStatus.odometer?.length == 59970.5)
        #expect(vehicleStatus.battery12V == 87)
        #expect(vehicleStatus.syncDate == Date(timeIntervalSince1970: 1779027031))
        #expect(vehicleStatus.location.latitude == 51.181234)
        #expect(vehicleStatus.location.longitude == 5.541234)
        #expect(vehicleStatus.lockStatus == .locked)
        #expect(vehicleStatus.climateStatus.airControlOn == false)
        #expect(vehicleStatus.climateStatus.defrostOn == false)
        #expect(vehicleStatus.climateStatus.steeringWheelHeatingOn == false)
        #expect(vehicleStatus.climateStatus.temperature == Temperature( value: 15.0, units: .celsius ))
        #expect(vehicleStatus.doorOpen?.anyOpen == false)
        #expect(vehicleStatus.trunkOpen == false)
        #expect(vehicleStatus.hoodOpen == false)
        #expect(vehicleStatus.tirePressureWarning?.all == false)
        #expect(vehicleStatus.tirePressureWarning?.frontLeft == true)
        #expect(vehicleStatus.evStatus?.evRange.percentage == 34.0)
        #expect(vehicleStatus.evStatus?.evRange.range == Distance(length: 140.0, units: .kilometers))
        #expect(vehicleStatus.evStatus?.targetSocAC == 100)
        #expect(vehicleStatus.evStatus?.targetSocDC == 80)
        #expect(vehicleStatus.evStatus?.currentTargetSOC == 100)
        #expect(vehicleStatus.evStatus?.pluggedIn == true)
        #expect(vehicleStatus.evStatus?.charging == true)
        #expect(vehicleStatus.evStatus?.plugType == .acCharger)
        #expect(vehicleStatus.evStatus?.knownPlugType == .acCharger)
        #expect(vehicleStatus.engineOn == true)
    }

    @Test("HyEuAPIClient parsing")
    @BetterBlueActor func testHyClientParsingCCNC() throws {
        let data = Data(HyEuSampleJSON.vehicleStatusCCNC.utf8)
        let parkData = Data(HyEuSampleJSON.parkResponse.utf8)
        let vehicleData = Data(HyEuSampleJSON.vehiclesList.utf8)
        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: UUID().uuidString
        )

        let client = HyundaiEuropeAPIClient(configuration: config)
        let vehicles:[Vehicle] = try client.parseVehiclesResponse(vehicleData)

        let vehicleStatus = try client.parseVehicleStatusResponse(data, parkData, for: vehicles[1])
        #expect(vehicleStatus.odometer?.length == 10953.1)
        #expect(vehicleStatus.battery12V == 78)
        #expect(vehicleStatus.syncDate == Date(timeIntervalSince1970: 1778941310.471))
        #expect(vehicleStatus.location.latitude == 50.803116000000002)
        #expect(vehicleStatus.location.longitude == 10.117241000000001)
        #expect(vehicleStatus.lockStatus == .locked)
        #expect(vehicleStatus.climateStatus.airControlOn == false)
        #expect(vehicleStatus.climateStatus.defrostOn == false)
        #expect(vehicleStatus.climateStatus.steeringWheelHeatingOn == false)
        #expect(vehicleStatus.climateStatus.temperature == Temperature(
            value: Temperature.Units.fahrenheit.convert(Temperature.minimum, to: .celsius), units: .celsius ))
        #expect(vehicleStatus.doorOpen?.anyOpen == true)
        #expect(vehicleStatus.trunkOpen == true)
        #expect(vehicleStatus.hoodOpen == false)
        #expect(vehicleStatus.tirePressureWarning?.all == false)
        #expect(vehicleStatus.tirePressureWarning?.frontLeft == true)
        #expect(vehicleStatus.evStatus?.evRange.percentage == 58.0)
        #expect(vehicleStatus.evStatus?.evRange.range == Distance(length: 277.0, units: .kilometers))
        #expect(vehicleStatus.evStatus?.targetSocAC == 100)
        #expect(vehicleStatus.evStatus?.targetSocDC == 80)
        // CCS2 reports a fastened cable without distinguishing AC vs DC, so
        // `pluggedIn` is true while `knownPlugType` and `currentTargetSOC` are nil.
        #expect(vehicleStatus.evStatus?.currentTargetSOC == nil)
        #expect(vehicleStatus.evStatus?.pluggedIn == true)
        #expect(vehicleStatus.evStatus?.charging == true)
        #expect(vehicleStatus.evStatus?.knownPlugType == nil)
        #expect(vehicleStatus.gasRange == nil)
        #expect(vehicleStatus.engineOn == true)
    }

    @Test("CCS2 PHEV parses gasRange from FuelLevel/DTE.ICE and prefers DTE.EV for evRange (BetterBlue#139)")
    @BetterBlueActor func testHyClientParsingCCS2PHEV() throws {
        let json = """
        {
          "resMsg": {
            "lastUpdateTime": "1765275700000",
            "state": {
              "Vehicle": {
                "DrivingReady": 0,
                "Electronics": { "Battery": { "Level": 85 } },
                "Drivetrain": {
                  "Odometer": 12345.0,
                  "FuelSystem": {
                    "FuelLevel": 100,
                    "LowFuelWarning": 0,
                    "DTE": { "EV": 0, "ICE": 551, "Total": 551, "Unit": 1 }
                  }
                },
                "Green": {
                  "BatteryManagement": { "BatteryRemain": { "Ratio": 15 } },
                  "ChargingInformation": {
                    "Charging": { "RemainTime": 0 },
                    "ConnectorFastening": { "State": 0 },
                    "TargetSoC": { "Standard": 100, "Quick": 100 }
                  }
                }
              }
            }
          }
        }
        """
        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: UUID().uuidString
        )
        let client = HyundaiEuropeAPIClient(configuration: config)
        let phev = Vehicle(
            vin: "TESTPHEV000000001",
            regId: "REGPHEV",
            model: "Tucson PHEV",
            accountId: config.accountId,
            fuelType: .phev,
            generation: 2,
            odometer: Distance(length: 0, units: .kilometers),
            marketOptions: .hyundaiEurope(ccs2Supported: true)
        )

        let status = try client.parseVehicleStatusResponse(Data(json.utf8), nil, for: phev)
        let gas = try #require(status.gasRange)
        #expect(gas.percentage == 100)
        #expect(gas.range == Distance(length: 551, units: .kilometers))

        let ev = try #require(status.evStatus)
        #expect(ev.evRange.percentage == 15)
        #expect(ev.evRange.range == Distance(length: 0, units: .kilometers))
    }

    @Test("CCS2 ICE parses gasRange from FuelLevel and DTE.Total")
    @BetterBlueActor func testHyClientParsingCCS2ICE() throws {
        let json = """
        {
          "resMsg": {
            "lastUpdateTime": "1765275700000",
            "state": {
              "Vehicle": {
                "Drivetrain": {
                  "Odometer": 5000.0,
                  "FuelSystem": {
                    "FuelLevel": 72,
                    "DTE": { "Total": 620, "Unit": 1 }
                  }
                }
              }
            }
          }
        }
        """
        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: UUID().uuidString
        )
        let client = HyundaiEuropeAPIClient(configuration: config)
        let gasCar = Vehicle(
            vin: "TESTICE0000000001",
            regId: "REGICE",
            model: "Tucson",
            accountId: config.accountId,
            fuelType: .gas,
            generation: 2,
            odometer: Distance(length: 0, units: .kilometers),
            marketOptions: .hyundaiEurope(ccs2Supported: true)
        )

        let status = try client.parseVehicleStatusResponse(Data(json.utf8), nil, for: gasCar)
        let gas = try #require(status.gasRange)
        #expect(gas.percentage == 72)
        #expect(gas.range == Distance(length: 620, units: .kilometers))
        #expect(status.evStatus == nil)
    }

    @Test("Legacy EU PHEV parses both gasRange and evStatus")
    @BetterBlueActor func testHyClientParsingLegacyPHEV() throws {
        let json = """
        {
          "resMsg": {
            "vehicleStatusInfo": {
              "vehicleStatus": {
                "time": "20261209100000",
                "fuelLevel": 80,
                "dte": { "value": 450, "unit": 1 },
                "evStatus": {
                  "batteryStatus": 60,
                  "batteryCharge": false,
                  "batteryPlugin": 0,
                  "drvDistance": [
                    {
                      "rangeByFuel": {
                        "evModeRange": { "value": 32, "unit": 1 },
                        "gasModeRange": { "value": 480, "unit": 1 }
                      }
                    }
                  ]
                }
              }
            }
          }
        }
        """
        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: UUID().uuidString
        )
        let client = HyundaiEuropeAPIClient(configuration: config)
        let phev = Vehicle(
            vin: "TESTLPHEV00000001",
            regId: "REGLPHEV",
            model: "Tucson PHEV",
            accountId: config.accountId,
            fuelType: .phev,
            generation: 2,
            odometer: Distance(length: 0, units: .kilometers),
            marketOptions: .hyundaiEurope(ccs2Supported: false)
        )

        let status = try client.parseVehicleStatusResponse(Data(json.utf8), nil, for: phev)
        let gas = try #require(status.gasRange)
        #expect(gas.percentage == 80)
        #expect(gas.range == Distance(length: 480, units: .kilometers))

        let ev = try #require(status.evStatus)
        #expect(ev.evRange.percentage == 60)
        #expect(ev.evRange.range == Distance(length: 32, units: .kilometers))
    }
}
